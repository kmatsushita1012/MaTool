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
    let productId: String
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
    case requiresInput(transactionId: String, productId: String)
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
    func purchase(festivalId: Festival.ID, productId: String, name: String, userRole: UserRole) async throws -> SponsorshipPurchaseOutcome
    func restorePurchases(userRole: UserRole) async throws -> SponsorshipRestoreOutcome
    func loadPurchaseDrafts() async -> [SponsorshipPurchaseDraft]
}

struct SponsorshipUsecase: SponsorshipUsecaseProtocol {
    private static let draftsKey = "sponsorshipPurchaseDrafts"

    @Dependency(SponsorshipDataFetcherKey.self) private var dataFetcher
    @Dependency(\.storeKitClient) private var storeKitClient
    @Dependency(\.userDefaultsClient) private var userDefaultsClient
    @Dependency(\.values) private var values

    func loadProducts() async throws -> [SponsorshipProduct] {
        let storeProducts = try await storeKitClient.sponsorshipProducts()
        return try SponsorshipProductCatalog.make(
            storeProducts: storeProducts,
            ids: values.sponsorshipProductIDs
        ).products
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
        productId: String,
        name: String,
        userRole: UserRole
    ) async throws -> SponsorshipPurchaseOutcome {
        let ids = values.sponsorshipProductIDs
        guard let (plan, mode) = Self.productDetails(for: productId, ids: ids) else {
            throw AppError.validation(.badRequest("協賛商品が見つかりません。"))
        }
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

        let existingDraft = drafts.first(where: {
            $0.productId == productId && $0.appAccountToken == token && $0.ownerId == ownerId
        })
        let unfinishedTransactions = await storeKitClient.unfinishedTransactions()
        let unfinishedTransaction = unfinishedTransactions.first(where: {
            $0.productId == productId
                && ($0.appAccountToken == token || (plan == .silver && existingDraft == nil))
        })

        if let existingDraft {
            guard let transaction = unfinishedTransaction,
                  existingDraft.transactionId == nil || existingDraft.transactionId == transaction.transactionId else {
                return .recoveryRequired(transactionId: existingDraft.transactionId)
            }
            var linkedDraft = existingDraft
            linkedDraft.transactionId = transaction.transactionId
            replaceDraft(linkedDraft, in: &drafts)
            try savePurchaseDrafts(drafts)
            return purchaseOutcome(for: try await recover(transaction, draft: linkedDraft, userRole: userRole))
        }
        if let transaction = unfinishedTransaction {
            return purchaseOutcome(for: try await recover(transaction, draft: nil, userRole: userRole))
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
            switch try await storeKitClient.purchase(productId: productId, appAccountToken: token) {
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
            if await storeKitClient.unfinishedTransactions().contains(where: { $0.appAccountToken == token && $0.productId == productId }) {
                throw error
            }
            try? await removeDraft(draft)
            throw error
        }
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
            dataFetcher: dataFetcher,
            productIDs: values.sponsorshipProductIDs
        )
        try await finishRecovery(result, transaction: transaction)
        return result
    }

    private func recover(
        _ transaction: StoreKitTransactionInfo,
        userRole: UserRole
    ) async throws -> SponsorshipTransactionRecoveryResult {
        let drafts = await loadPurchaseDrafts()
        let draft = drafts.first(where: { $0.transactionId == transaction.transactionId })
            ?? drafts.first(where: {
                $0.productId == transaction.productId && $0.appAccountToken == transaction.appAccountToken
            })
        return try await recover(transaction, draft: draft, userRole: userRole)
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
                ($0.productId == values.sponsorshipProductIDs[.silverSingle]
                    || $0.productId == values.sponsorshipProductIDs[.silverAnnual])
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
        guard let samePlanAnnualProductId = Self.annualProductId(for: plan, ids: values.sponsorshipProductIDs) else {
            throw AppError.validation(.badRequest("年額協賛商品の Product ID が設定されていません。"))
        }
        let activeContracts = await storeKitClient.allTransactions().filter {
            $0.productId == samePlanAnnualProductId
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
            updated.removeAll {
                $0.transactionId == transaction.transactionId
                    || ($0.productId == transaction.productId && $0.appAccountToken == transaction.appAccountToken)
            }
            try savePurchaseDrafts(updated)
        case .revoked:
            try await storeKitClient.finish(transactionId: transaction.transactionId)
            let drafts = await loadPurchaseDrafts()
            var updated = drafts
            updated.removeAll {
                $0.transactionId == transaction.transactionId
                    || ($0.productId == transaction.productId && $0.appAccountToken == transaction.appAccountToken)
            }
            try savePurchaseDrafts(updated)
        case .failed, .requiresInput, .ignored:
            break
        }
    }

    private func removeDraft(_ draft: SponsorshipPurchaseDraft) async throws {
        var drafts = await loadPurchaseDrafts()
        drafts.removeAll {
            $0.appAccountToken == draft.appAccountToken && $0.productId == draft.productId
        }
        try savePurchaseDrafts(drafts)
    }

    private func savePurchaseDrafts(_ drafts: [SponsorshipPurchaseDraft]) throws {
        let data = try JSONEncoder().encode(drafts)
        userDefaultsClient.setData(data, Self.draftsKey)
    }

    private func replaceDraft(_ draft: SponsorshipPurchaseDraft, in drafts: inout [SponsorshipPurchaseDraft]) {
        if let index = drafts.firstIndex(where: {
            $0.appAccountToken == draft.appAccountToken && $0.productId == draft.productId
        }) {
            drafts[index] = draft
        } else {
            drafts.append(draft)
        }
    }

    private static func productDetails(
        for productId: String,
        ids: [SponsorshipProductID: String]
    ) -> (SponsorshipPlan, SponsorshipPurchaseMode)? {
        guard let productID = SponsorshipProductID.allCases.first(where: { ids[$0] == productId }) else {
            return nil
        }
        return switch productID {
        case .silverSingle: (.silver, .single)
        case .silverAnnual: (.silver, .annual)
        case .goldSingle: (.gold, .single)
        case .goldAnnual: (.gold, .annual)
        case .platinumSingle: (.platinum, .single)
        case .platinumAnnual: (.platinum, .annual)
        }
    }

    private static func annualProductId(
        for plan: SponsorshipPlan,
        ids: [SponsorshipProductID: String]
    ) -> String? {
        switch plan {
        case .silver: ids[.silverAnnual]
        case .gold: ids[.goldAnnual]
        case .platinum: ids[.platinumAnnual]
        }
    }

}

enum SponsorshipUsecaseKey: DependencyKey {
    static let liveValue: any SponsorshipUsecaseProtocol = SponsorshipUsecase()
}
