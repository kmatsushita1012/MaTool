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
    func recoverUnfinishedPurchases(userRole: UserRole) async -> [SponsorshipTransactionRecoveryResult]
    func recover(_ transaction: StoreKitTransactionInfo, userRole: UserRole) async throws -> SponsorshipTransactionRecoveryResult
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

        let ownerId: String?
        let token: UUID
        switch (plan, userRole) {
        case (.silver, .guest):
            ownerId = nil
            token = UUID()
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

        var drafts = await loadPurchaseDrafts()
        let existingDraft = drafts.first(where: {
            $0.productId == productId && ($0.appAccountToken == token || plan == .silver)
        })
        let unfinishedTransaction = await storeKitClient.unfinishedTransactions().first(where: {
            $0.productId == productId
                && ($0.appAccountToken == token || plan == .silver)
        })
        if let existingDraft {
            return .recoveryRequired(transactionId: existingDraft.transactionId)
        }
        if let unfinishedTransaction {
            return .recoveryRequired(transactionId: unfinishedTransaction.transactionId)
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
                var updatedDraft = draft
                updatedDraft.transactionId = transaction.transactionId
                drafts = await loadPurchaseDrafts()
                replaceDraft(updatedDraft, in: &drafts)
                try savePurchaseDrafts(drafts)
                let result = try await recoverSponsorshipTransaction(
                    transaction,
                    draft: updatedDraft,
                    userRole: userRole,
                    storeKitClient: storeKitClient,
                    dataFetcher: dataFetcher,
                    productIDs: values.sponsorshipProductIDs
                )
                try await finishRecovery(result, transaction: transaction)
                switch result {
                case .claimed(let purchaseResult): return .completed(purchaseResult)
                case .alreadyClaimed(let lookup): return .alreadyClaimed(lookup)
                case .requiresInput(let transactionId, let productId):
                    return .requiresInput(transactionId: transactionId, productId: productId)
                case .revoked(let transactionId):
                    return .revoked(transactionId: transactionId)
                case .failed(let transactionId, _):
                    return .recoveryRequired(transactionId: transactionId)
                case .ignored:
                    return .ignored
                }
            }
        } catch {
            // StoreKit errors before a transaction exists are not recoverable purchases.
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

    func recoverUnfinishedPurchases(userRole: UserRole) async -> [SponsorshipTransactionRecoveryResult] {
        let transactions = await storeKitClient.unfinishedTransactions()
        var results: [SponsorshipTransactionRecoveryResult] = []
        for transaction in transactions {
            guard values.sponsorshipProductIDs.all.contains(transaction.productId) else { continue }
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
        return results
    }

    func recover(
        _ transaction: StoreKitTransactionInfo,
        userRole: UserRole
    ) async throws -> SponsorshipTransactionRecoveryResult {
        let drafts = await loadPurchaseDrafts()
        let draft = drafts.first(where: { $0.transactionId == transaction.transactionId })
            ?? drafts.first(where: {
                $0.productId == transaction.productId && $0.appAccountToken == transaction.appAccountToken
            })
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

    func loadPurchaseDrafts() async -> [SponsorshipPurchaseDraft] {
        guard let data = userDefaultsClient.data(Self.draftsKey) else { return [] }
        do {
            return try JSONDecoder().decode([SponsorshipPurchaseDraft].self, from: data)
        } catch {
            userDefaultsClient.setData(nil, Self.draftsKey)
            return []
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
                ($0.productId == values.sponsorshipProductIDs.silverSingle
                    || $0.productId == values.sponsorshipProductIDs.silverAnnual)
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
        let samePlanAnnualProductId = Self.annualProductId(for: plan, ids: values.sponsorshipProductIDs)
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
        ids: SponsorshipProductIDs
    ) -> (SponsorshipPlan, SponsorshipPurchaseMode)? {
        switch productId {
        case ids.silverSingle: (.silver, .single)
        case ids.silverAnnual: (.silver, .annual)
        case ids.goldSingle: (.gold, .single)
        case ids.goldAnnual: (.gold, .annual)
        case ids.platinumSingle: (.platinum, .single)
        case ids.platinumAnnual: (.platinum, .annual)
        default: nil
        }
    }

    private static func annualProductId(for plan: SponsorshipPlan, ids: SponsorshipProductIDs) -> String {
        switch plan {
        case .silver: ids.silverAnnual
        case .gold: ids.goldAnnual
        case .platinum: ids.platinumAnnual
        }
    }
}

enum SponsorshipUsecaseKey: DependencyKey {
    static let liveValue: any SponsorshipUsecaseProtocol = SponsorshipUsecase()
}
