import Dependencies
import Foundation
import Shared

extension DependencyValues {
    var sponsorshipUsecase: any SponsorshipUsecaseProtocol {
        get { self[SponsorshipUsecaseKey.self] }
        set { self[SponsorshipUsecaseKey.self] = newValue }
    }
}

struct SponsorshipPurchaseDraft: Codable, Equatable, Sendable {
    let festivalId: Festival.ID
    let productId: SponsorshipProductID
    let name: String
    let ownerId: String?
    let appAccountToken: UUID
    var transactionId: String?
}

enum SponsorshipPurchaseOutcome: Equatable, Sendable {
    case completed(PurchaseResult)
    case alreadyClaimed(PurchaseLookupResponse)
    case pending
    case cancelled
    case recoveryRequired(transactionId: String?)
    case requiresInput(transactionId: String, productId: SponsorshipProductID)
    case revoked(transactionId: String)
    case ignored
}

enum SponsorshipRestoreOutcome: Equatable, Sendable {
    case cancelled
    case restored([SponsorshipTransactionRecoveryResult])
}

protocol SponsorshipUsecaseProtocol: Sendable {
    func loadProducts() async throws -> [SponsorshipProduct]
    func loadPublicSponsorships(festivalId: Festival.ID) async throws -> SponsorshipCreditsResponse
    func loadAdvertiserSponsorships() async throws -> [AdvertiserSponsorship]
    func loadAdvertiserPurchases() async throws -> [PurchaseHistoryItem]
    func purchase(festivalId: Festival.ID, productId: SponsorshipProductID, name: String, userRole: UserRole) async throws -> SponsorshipPurchaseOutcome
    func recoverPurchase(transactionId: String, festivalId: Festival.ID, name: String, userRole: UserRole) async throws -> SponsorshipPurchaseOutcome
    func restorePurchases(userRole: UserRole) async throws -> SponsorshipRestoreOutcome
    func loadPurchaseDrafts() async -> [SponsorshipPurchaseDraft]
}

struct SponsorshipUsecase: SponsorshipUsecaseProtocol {
    private static let draftsKey = "sponsorshipPurchaseDrafts"

    @Dependency(SponsorshipDataFetcherKey.self) private var dataFetcher
    @Dependency(\.storeKitClient) private var storeKitClient
    @Dependency(\.userDefaultsClient) private var userDefaultsClient

    func loadProducts() async throws -> [SponsorshipProduct] {
        let storeProducts = try await storeKitClient.sponsorshipProducts()
        return try SponsorshipProductCatalog.make(storeProducts: storeProducts).products
    }

    func loadPublicSponsorships(festivalId: Festival.ID) async throws -> SponsorshipCreditsResponse {
        try await dataFetcher.fetchPublicSponsorships(festivalId: festivalId)
    }

    func loadAdvertiserSponsorships() async throws -> [AdvertiserSponsorship] {
        try await dataFetcher.fetchAdvertiserSponsorships()
    }

    func loadAdvertiserPurchases() async throws -> [PurchaseHistoryItem] {
        try await dataFetcher.fetchAdvertiserPurchases()
    }

    func purchase(
        festivalId: Festival.ID,
        productId: SponsorshipProductID,
        name: String,
        userRole: UserRole
    ) async throws -> SponsorshipPurchaseOutcome {
        let storeProductID = productId.rawValue
        let (plan, mode) = Self.productDetails(for: productId)
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty else {
            throw AppError.validation(.badRequest("協賛名を入力してください。"))
        }

        var drafts = await loadPurchaseDrafts()
        let ownerId: String?
        let token: UUID
        switch (plan, userRole) {
        case (.silver, .guest):
            ownerId = nil
            token = drafts.first(where: { $0.productId == productId && $0.ownerId == nil })?.appAccountToken ?? UUID()
        case (.silver, _):
            throw AppError.auth(.forbidden("Silver購入はゲストとして開始してください。"))
        case (.gold, .advertiser(let advertiserId)), (.platinum, .advertiser(let advertiserId)):
            guard let ownerToken = UUID(uuidString: advertiserId) else {
                throw AppError.validation(.badRequest("広告主IDを購入Tokenに変換できません。"))
            }
            ownerId = advertiserId
            token = ownerToken
        default:
            throw AppError.auth(.unauthorized("広告主としてログインしてください。"))
        }

        let matchingDrafts = drafts.filter {
            $0.productId == productId && $0.appAccountToken == token && $0.ownerId == ownerId
        }
        let unfinishedTransactions = await storeKitClient.unfinishedTransactions().filter {
            $0.productId == storeProductID
                && ($0.appAccountToken == token || (plan == .silver && matchingDrafts.isEmpty))
        }
        let unfinishedTransactionIDs = Set(unfinishedTransactions.map(\.transactionId))
        let unlinkedDrafts = matchingDrafts.filter { $0.transactionId == nil }
        let existingDraft = matchingDrafts.first(where: {
            guard let transactionId = $0.transactionId else { return false }
            return unfinishedTransactionIDs.contains(transactionId)
        }) ?? (unlinkedDrafts.count == 1 ? unlinkedDrafts.first : nil)
            ?? (matchingDrafts.count == 1 ? matchingDrafts.first : nil)
        if existingDraft == nil, !matchingDrafts.isEmpty {
            return .recoveryRequired(transactionId: matchingDrafts.compactMap(\.transactionId).first)
        }

        if let existingDraft {
            if let transactionId = existingDraft.transactionId {
                guard let transaction = unfinishedTransactions.first(where: { $0.transactionId == transactionId }) else {
                    return .recoveryRequired(transactionId: transactionId)
                }
                return purchaseOutcome(for: try await recover(transaction, draft: existingDraft, userRole: userRole))
            }

            for transaction in unfinishedTransactions {
                let result = try await recover(transaction, draft: nil, userRole: userRole)
                switch result {
                case .requiresInput:
                    return purchaseOutcome(for: result)
                case .claimed, .alreadyClaimed, .revoked, .ignored:
                    continue
                case .failed:
                    return purchaseOutcome(for: result)
                }
            }
            return .recoveryRequired(transactionId: nil)
        }

        for transaction in unfinishedTransactions {
            let result = try await recover(transaction, draft: nil, userRole: userRole)
            switch result {
            case .requiresInput, .failed:
                return purchaseOutcome(for: result)
            case .claimed, .alreadyClaimed, .revoked, .ignored:
                continue
            }
        }

        let draft = SponsorshipPurchaseDraft(
            festivalId: festivalId,
            productId: productId,
            name: normalizedName,
            ownerId: ownerId,
            appAccountToken: token,
            transactionId: nil
        )
        try await validatePurchase(draft: draft, plan: plan, mode: mode, userRole: userRole)
        drafts.append(draft)
        try savePurchaseDrafts(drafts)

        do {
            switch try await storeKitClient.purchase(productId: storeProductID, appAccountToken: token) {
            case .cancelled:
                try await removeDraft(draft)
                return .cancelled
            case .pending:
                return .pending
            case .purchased(let transaction):
                var linkedDraft = draft
                linkedDraft.transactionId = transaction.transactionId
                drafts = await loadPurchaseDrafts()
                replaceDraft(linkedDraft, in: &drafts)
                try savePurchaseDrafts(drafts)
                return purchaseOutcome(for: try await recover(transaction, draft: linkedDraft, userRole: userRole))
            }
        } catch {
            // Preserve the draft when StoreKit has produced an unfinished transaction.
            if await storeKitClient.unfinishedTransactions().contains(where: { $0.appAccountToken == token && $0.productId == storeProductID }) {
                throw error
            }
            try? await removeDraft(draft)
            throw error
        }
    }

    func recoverPurchase(
        transactionId: String,
        festivalId: Festival.ID,
        name: String,
        userRole: UserRole
    ) async throws -> SponsorshipPurchaseOutcome {
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty else {
            throw AppError.validation(.badRequest("協賛名を入力してください。"))
        }
        guard let transaction = await storeKitClient.allTransactions().first(where: {
            $0.transactionId == transactionId
        }) else {
            return .recoveryRequired(transactionId: transactionId)
        }
        guard let productId = SponsorshipProductID(rawValue: transaction.productId),
              let token = transaction.appAccountToken else {
            return .ignored
        }

        let (plan, _) = Self.productDetails(for: productId)
        let ownerId: String?
        switch (plan, userRole) {
        case (.silver, .guest):
            ownerId = nil
        case (.silver, _):
            throw AppError.auth(.forbidden("Silver購入はゲストとして開始してください。"))
        case (.gold, .advertiser(let advertiserId)), (.platinum, .advertiser(let advertiserId)):
            guard UUID(uuidString: advertiserId) == token else {
                throw AppError.auth(.forbidden("この取引は現在の広告主のものではありません。"))
            }
            ownerId = advertiserId
        default:
            throw AppError.auth(.unauthorized("広告主としてログインしてください。"))
        }

        var drafts = await loadPurchaseDrafts()
        let transactionDrafts = drafts.filter { $0.transactionId == transactionId }
        guard transactionDrafts.count <= 1 else {
            return .recoveryRequired(transactionId: transactionId)
        }

        if let draft = transactionDrafts.first {
            guard draft.festivalId == festivalId,
                  draft.productId == productId,
                  draft.name == normalizedName,
                  draft.ownerId == ownerId,
                  draft.appAccountToken == token else {
                return .recoveryRequired(transactionId: transactionId)
            }
            return purchaseOutcome(for: try await recover(transaction, draft: draft, userRole: userRole))
        }

        let matchingDrafts = drafts.filter {
            $0.transactionId == nil
                && $0.festivalId == festivalId
                && $0.productId == productId
                && $0.name == normalizedName
                && $0.ownerId == ownerId
                && $0.appAccountToken == token
        }
        guard matchingDrafts.count <= 1 else {
            return .recoveryRequired(transactionId: transactionId)
        }

        let draft: SponsorshipPurchaseDraft
        if let pendingDraft = matchingDrafts.first,
           let index = drafts.firstIndex(of: pendingDraft) {
            var linkedDraft = pendingDraft
            linkedDraft.transactionId = transactionId
            drafts[index] = linkedDraft
            draft = linkedDraft
        } else {
            draft = SponsorshipPurchaseDraft(
                festivalId: festivalId,
                productId: productId,
                name: normalizedName,
                ownerId: ownerId,
                appAccountToken: token,
                transactionId: transactionId
            )
            drafts.append(draft)
        }
        try savePurchaseDrafts(drafts)
        return purchaseOutcome(for: try await recover(transaction, draft: draft, userRole: userRole))
    }

    func restorePurchases(userRole: UserRole) async throws -> SponsorshipRestoreOutcome {
        guard try await storeKitClient.synchronizePurchases() else { return .cancelled }
        let transactions = await storeKitClient.allTransactions()
        var results: [SponsorshipTransactionRecoveryResult] = []
        for transaction in transactions {
            do {
                results.append(try await recover(transaction, userRole: userRole))
            } catch let error as AppError {
                results.append(.failed(transactionId: transaction.transactionId, error: error))
            } catch {
                results.append(.failed(
                    transactionId: transaction.transactionId,
                    error: .system(.unexpected("購入の確認に失敗しました。"))
                ))
            }
        }
        return .restored(results)
    }

    func loadPurchaseDrafts() async -> [SponsorshipPurchaseDraft] {
        guard let data = userDefaultsClient.data(Self.draftsKey) else { return [] }
        do {
            return try JSONDecoder().decode([SponsorshipPurchaseDraft].self, from: data)
        } catch {
            userDefaultsClient.setData(nil, Self.draftsKey)
            return []
        }
    }

    private func recover(
        _ transaction: StoreKitTransactionInfo,
        draft: SponsorshipPurchaseDraft?,
        userRole: UserRole
    ) async throws -> SponsorshipTransactionRecoveryResult {
        let result = try await recoverSponsorshipTransaction(
            transaction,
            draft: draft,
            userRole: userRole,
            storeKitClient: storeKitClient,
            dataFetcher: dataFetcher
        )
        try await finishRecovery(result, transaction: transaction)
        return result
    }

    private func recover(
        _ transaction: StoreKitTransactionInfo,
        userRole: UserRole
    ) async throws -> SponsorshipTransactionRecoveryResult {
        let drafts = await loadPurchaseDrafts()
        if let transactionDraft = drafts.first(where: { $0.transactionId == transaction.transactionId }) {
            return try await recover(transaction, draft: transactionDraft, userRole: userRole)
        }
        return try await recover(transaction, draft: nil, userRole: userRole)
    }

    private func purchaseOutcome(
        for result: SponsorshipTransactionRecoveryResult
    ) -> SponsorshipPurchaseOutcome {
        switch result {
        case .claimed(let purchaseResult): .completed(purchaseResult)
        case .alreadyClaimed(let lookup): .alreadyClaimed(lookup)
        case .requiresInput(let transactionId, let productId):
            .requiresInput(transactionId: transactionId, productId: productId)
        case .revoked(let transactionId): .revoked(transactionId: transactionId)
        case .failed(let transactionId, _): .recoveryRequired(transactionId: transactionId)
        case .ignored: .ignored
        }
    }

    private func validatePurchase(
        draft: SponsorshipPurchaseDraft,
        plan: SponsorshipPlan,
        mode: SponsorshipPurchaseMode,
        userRole: UserRole
    ) async throws {
        let availability = try await dataFetcher.fetchAvailability(festivalId: draft.festivalId)
        guard !availability.editionId.isEmpty else {
            throw AppError.be(.notFound("対象年度が設定されていません。"))
        }
        if plan == .platinum, availability.platinumCount >= 20 {
            throw AppError.be(.conflict("Platinumの募集を停止しています。"))
        }

        if case .advertiser = userRole {
            let sponsorships = try await dataFetcher.fetchAdvertiserSponsorships()
            if sponsorships.contains(where: {
                $0.festivalId == draft.festivalId && $0.sponsorship.editionId == availability.editionId
                    && $0.sponsorship.revokedAt == nil
            }) {
                throw AppError.be(.conflict("この祭典では既に協賛資格があります。"))
            }
        } else {
            let signedInfos = await storeKitClient.allTransactions().filter {
                ($0.productId == SponsorshipProductID.silverSingle.rawValue
                    || $0.productId == SponsorshipProductID.silverAnnual.rawValue)
                    && $0.revocationDate == nil
            }.map(\.signedTransactionInfo)
            let entitlement = try await dataFetcher.fetchEntitlement(
                festivalId: draft.festivalId,
                signedTransactionInfos: signedInfos
            )
            guard entitlement.editionId == availability.editionId else {
                throw AppError.be(.conflict("対象年度が切り替わりました。再取得してください。"))
            }
            if entitlement.plan != nil {
                throw AppError.be(.conflict("この祭典では既に協賛資格があります。"))
            }
        }

        guard mode == .annual else { return }
        let samePlanAnnualProductID = Self.annualProductID(for: plan).rawValue
        let activeContracts = await storeKitClient.allTransactions().filter {
            $0.productId == samePlanAnnualProductID
                && ($0.expirationDate ?? .distantFuture) > Date()
                && $0.revocationDate == nil
        }
        for transaction in activeContracts {
            let lookup = try await dataFetcher.lookup(signedTransactionInfo: transaction.signedTransactionInfo)
            guard let currentFestivalId = lookup.festivalId else {
                throw AppError.be(.conflict("既存の年額契約を確認できません。復元してから再試行してください。"))
            }
            if currentFestivalId != draft.festivalId {
                throw AppError.be(.conflict("同一プランの年額契約は別の祭典で有効です。当年度購入を選択してください。"))
            }
            throw AppError.be(.conflict("このプランの年額契約は既に有効です。"))
        }
    }

    private func finishRecovery(
        _ result: SponsorshipTransactionRecoveryResult,
        transaction: StoreKitTransactionInfo
    ) async throws {
        switch result {
        case .claimed, .alreadyClaimed:
            let drafts = await loadPurchaseDrafts()
            var updated = drafts
            updated.removeAll { $0.transactionId == transaction.transactionId }
            try savePurchaseDrafts(updated)
        case .revoked:
            await storeKitClient.finish(transactionId: transaction.transactionId)
            let drafts = await loadPurchaseDrafts()
            var updated = drafts
            updated.removeAll { $0.transactionId == transaction.transactionId }
            try savePurchaseDrafts(updated)
        case .failed, .requiresInput, .ignored:
            break
        }
    }

    private func removeDraft(_ draft: SponsorshipPurchaseDraft) async throws {
        var drafts = await loadPurchaseDrafts()
        drafts.removeAll { $0 == draft }
        try savePurchaseDrafts(drafts)
    }

    private func savePurchaseDrafts(_ drafts: [SponsorshipPurchaseDraft]) throws {
        let data = try JSONEncoder().encode(drafts)
        userDefaultsClient.setData(data, Self.draftsKey)
    }

    private func replaceDraft(_ draft: SponsorshipPurchaseDraft, in drafts: inout [SponsorshipPurchaseDraft]) {
        if let index = drafts.firstIndex(where: {
            $0.festivalId == draft.festivalId
                && $0.productId == draft.productId
                && $0.ownerId == draft.ownerId
                && $0.appAccountToken == draft.appAccountToken
                && ($0.transactionId == nil || $0.transactionId == draft.transactionId)
        }) {
            drafts[index] = draft
        } else {
            drafts.append(draft)
        }
    }

    private static func productDetails(
        for productID: SponsorshipProductID
    ) -> (SponsorshipPlan, SponsorshipPurchaseMode) {
        switch productID {
        case .silverSingle: (.silver, .single)
        case .silverAnnual: (.silver, .annual)
        case .goldSingle: (.gold, .single)
        case .goldAnnual: (.gold, .annual)
        case .platinumSingle: (.platinum, .single)
        case .platinumAnnual: (.platinum, .annual)
        }
    }

    private static func annualProductID(for plan: SponsorshipPlan) -> SponsorshipProductID {
        switch plan {
        case .silver: .silverAnnual
        case .gold: .goldAnnual
        case .platinum: .platinumAnnual
        }
    }

}

enum SponsorshipUsecaseKey: DependencyKey {
    static let liveValue: any SponsorshipUsecaseProtocol = SponsorshipUsecase()
}
