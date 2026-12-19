import Dependencies
import Foundation
import Shared

extension DependencyValues {
    var sponsorshipUsecase: any SponsorshipUsecaseProtocol {
        get { self[SponsorshipUsecaseKey.self] }
        set { self[SponsorshipUsecaseKey.self] = newValue }
    }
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

enum SponsorshipPurchaseDraftResolutionOutcome: Equatable, Sendable {
    case pendingOrUnknown
    case notFound
    case ambiguous
    case unfinishedTransactions([String])
}

enum SponsorshipTransactionRecoveryResult: Equatable, Sendable {
    case claimed(PurchaseResult)
    case alreadyClaimed(PurchaseLookupResponse)
    case requiresInput(transactionId: String, productId: SponsorshipProductID)
    case revoked(transactionId: String)
    case failed(transactionId: String, error: AppError)
    case ignored
}

protocol SponsorshipUsecaseProtocol: Sendable {
    func loadProducts() async throws -> [SponsorshipProduct]
    func loadActiveAnnualContracts() async throws -> [SponsorshipAnnualContractSnapshot]
    func fetchCurrentEntitlement(festivalId: Festival.ID) async throws -> SponsorshipEntitlementResponse
    func loadPublicSponsorships(festivalId: Festival.ID) async throws -> SponsorshipCreditsResponse
    func loadAvailability(festivalId: Festival.ID) async throws -> SponsorshipAvailabilityResponse
    func loadPublicSponsorshipsCache(festivalId: Festival.ID) async throws -> SponsorshipCreditsResponse?
    func savePublicSponsorshipsCache(_ response: SponsorshipCreditsResponse) async throws
    func deletePublicSponsorshipsCache(festivalId: Festival.ID, editionId: Edition.ID) async
    func loadAdvertiserSponsorships() async throws -> [AdvertiserSponsorship]
    func loadAdvertiserPurchases() async throws -> [PurchaseHistoryItem]
    func purchase(festivalId: Festival.ID, productId: SponsorshipProductID, name: String, userRole: UserRole)
        async throws -> SponsorshipPurchaseOutcome
    func recoverPurchase(transactionId: String, festivalId: Festival.ID, name: String, userRole: UserRole) async throws
        -> SponsorshipPurchaseOutcome
    func resolveUnlinkedPurchaseDraft(
        festivalId: Festival.ID, productId: SponsorshipProductID, name: String, userRole: UserRole
    ) async throws -> SponsorshipPurchaseDraftResolutionOutcome
    func restorePurchases(userRole: UserRole) async throws -> SponsorshipRestoreOutcome
    func loadPurchaseDrafts() async -> [SponsorshipPurchaseDraft]
}

struct SponsorshipUsecase: SponsorshipUsecaseProtocol {

    @Dependency(SponsorshipDataFetcherKey.self) private var dataFetcher
    @Dependency(\.storeKitClient) private var storeKitClient
    @Dependency(UserDefaltsManagerKey.self) private var userDefaultsManager

    func loadProducts() async throws -> [SponsorshipProduct] {
        let storeProducts = try await storeKitClient.sponsorshipProducts()
        return try SponsorshipProductCatalog.make(storeProducts: storeProducts).products
    }

    func loadActiveAnnualContracts() async throws -> [SponsorshipAnnualContractSnapshot] {
        let productIDs = Set(SponsorshipProductID.allCases.filter { $0.purchaseMode == .annual })
        return try await loadActiveAnnualContracts(for: productIDs)
    }

    func fetchCurrentEntitlement(festivalId: Festival.ID) async throws -> SponsorshipEntitlementResponse {
        let signedTransactionInfos = await storeKitClient.allTransactions().filter {
            ($0.productId == SponsorshipProductID.silverSingle.rawValue
                || $0.productId == SponsorshipProductID.silverAnnual.rawValue)
                && $0.revocationDate == nil
        }.map(\.signedTransactionInfo)
        return try await dataFetcher.fetchEntitlement(
            festivalId: festivalId,
            signedTransactionInfos: signedTransactionInfos
        )
    }

    func loadPublicSponsorships(festivalId: Festival.ID) async throws -> SponsorshipCreditsResponse {
        try await dataFetcher.fetchPublicSponsorships(festivalId: festivalId)
    }

    func loadAvailability(festivalId: Festival.ID) async throws -> SponsorshipAvailabilityResponse {
        try await dataFetcher.fetchAvailability(festivalId: festivalId)
    }

    func loadPublicSponsorshipsCache(festivalId: Festival.ID) async throws -> SponsorshipCreditsResponse? {
        guard let cache = try userDefaultsManager.loadSponsorshipCreditsCache(festivalId: festivalId) else {
            return nil
        }
        return SponsorshipCreditsResponse(
            festivalId: cache.festivalId,
            editionId: cache.editionId,
            credits: cache.credits
        )
    }

    func savePublicSponsorshipsCache(_ response: SponsorshipCreditsResponse) async throws {
        try userDefaultsManager.saveSponsorshipCreditsCache(SponsorshipCreditsCache(response))
    }

    func deletePublicSponsorshipsCache(festivalId: Festival.ID, editionId: Edition.ID) async {
        userDefaultsManager.deleteSponsorshipCreditsCache(festivalId: festivalId, editionId: editionId)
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
        try await SponsorshipPurchaseGate.shared.withExclusiveAccess {
            try Task.checkCancellation()
            return try await performPurchase(
                festivalId: festivalId,
                productId: productId,
                name: name,
                userRole: userRole
            )
        }
    }

    private func performPurchase(
        festivalId: Festival.ID,
        productId: SponsorshipProductID,
        name: String,
        userRole: UserRole
    ) async throws -> SponsorshipPurchaseOutcome {
        let storeProductID = productId.rawValue
        let plan = productId.plan
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty else {
            throw AppError.validation(.badRequest("協賛名を入力してください。"))
        }

        var drafts = await loadPurchaseDrafts()
        let token = candidateAppAccountToken(for: productId, userRole: userRole, drafts: drafts)
        let identity = try validatedPurchaser(productId: productId, userRole: userRole, token: token)
        let ownerId = identity.ownerId

        let matchingDrafts = matchingSponsorshipPurchaseDrafts(
            productID: productId,
            ownerId: ownerId,
            appAccountToken: token,
            drafts: drafts
        )
        let unfinishedTransactions = await storeKitClient.unfinishedTransactions().filter {
            $0.productId == storeProductID
                && ($0.appAccountToken == token || (plan == .silver && matchingDrafts.isEmpty))
        }
        let unfinishedTransactionIDs = Set(unfinishedTransactions.map(\.transactionId))
        let draftMatch = selectSponsorshipPurchaseDraft(
            from: matchingDrafts,
            unfinishedTransactionIDs: unfinishedTransactionIDs
        )
        let existingDraft: SponsorshipPurchaseDraft?
        switch draftMatch {
        case .none: existingDraft = nil
        case .unique(let draft): existingDraft = draft
        case .ambiguous:
            return .recoveryRequired(transactionId: matchingDrafts.compactMap(\.transactionId).first)
        }

        if let existingDraft {
            if let transactionId = existingDraft.transactionId {
                guard let transaction = unfinishedTransactions.first(where: { $0.transactionId == transactionId })
                else {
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
        try await validatePurchase(draft: draft)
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
            if await storeKitClient.unfinishedTransactions().contains(where: {
                $0.appAccountToken == token && $0.productId == storeProductID
            }) {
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
        try await SponsorshipPurchaseGate.shared.withExclusiveAccess {
            try Task.checkCancellation()
            return try await performRecovery(
                transactionId: transactionId,
                festivalId: festivalId,
                name: name,
                userRole: userRole
            )
        }
    }

    private func performRecovery(
        transactionId: String,
        festivalId: Festival.ID,
        name: String,
        userRole: UserRole
    ) async throws -> SponsorshipPurchaseOutcome {
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty else {
            throw AppError.validation(.badRequest("協賛名を入力してください。"))
        }
        guard
            let transaction = await storeKitClient.allTransactions().first(where: {
                $0.transactionId == transactionId
            })
        else {
            return .recoveryRequired(transactionId: transactionId)
        }
        guard let productId = SponsorshipProductID(rawValue: transaction.productId),
            let token = transaction.appAccountToken
        else {
            return .ignored
        }

        let identity = try validatedPurchaser(productId: productId, userRole: userRole, token: token)
        let ownerId = identity.ownerId

        var drafts = await loadPurchaseDrafts()
        switch matchSponsorshipTransactionDraft(transactionId: transactionId, drafts: drafts) {
        case .ambiguous:
            return .recoveryRequired(transactionId: transactionId)
        case .unique(let draft):
            guard draft.festivalId == festivalId,
                draft.productId == productId,
                draft.name == normalizedName,
                draft.ownerId == ownerId,
                draft.appAccountToken == token
            else {
                return .recoveryRequired(transactionId: transactionId)
            }
            return purchaseOutcome(for: try await recover(transaction, draft: draft, userRole: userRole))
        case .none:
            break
        }

        // 既知取引・既知系列は現在の未紐付けdraftを消費しない。
        if transaction.revocationDate != nil {
            return purchaseOutcome(for: try await recover(transaction, draft: nil, userRole: userRole))
        }
        let lookup = try await dataFetcher.lookup(signedTransactionInfo: transaction.signedTransactionInfo)
        if lookup.isClaimed || lookup.festivalId != nil {
            return purchaseOutcome(
                for: try await recover(transaction, draft: nil, userRole: userRole, knownLookup: lookup))
        }

        let pendingDraft: SponsorshipPurchaseDraft?
        switch matchUnlinkedSponsorshipDraft(
            festivalId: festivalId,
            productID: productId,
            name: normalizedName,
            ownerId: ownerId,
            appAccountToken: token,
            drafts: drafts
        ) {
        case .ambiguous:
            return .recoveryRequired(transactionId: transactionId)
        case .unique(let draft): pendingDraft = draft
        case .none: pendingDraft = nil
        }

        let draft: SponsorshipPurchaseDraft
        if let pendingDraft,
            let index = drafts.firstIndex(of: pendingDraft)
        {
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
        return purchaseOutcome(
            for: try await recover(transaction, draft: draft, userRole: userRole, knownLookup: lookup))
    }

    func restorePurchases(userRole: UserRole) async throws -> SponsorshipRestoreOutcome {
        try await SponsorshipPurchaseGate.shared.withExclusiveAccess {
            try Task.checkCancellation()
            return try await performRestore(userRole: userRole)
        }
    }

    private func performRestore(userRole: UserRole) async throws -> SponsorshipRestoreOutcome {
        guard try await storeKitClient.synchronizePurchases() else { return .cancelled }
        let transactions = await storeKitClient.allTransactions()
        var results: [SponsorshipTransactionRecoveryResult] = []
        for transaction in transactions {
            do {
                results.append(try await recover(transaction, userRole: userRole))
            } catch let error as AppError {
                results.append(.failed(transactionId: transaction.transactionId, error: error))
            } catch {
                results.append(
                    .failed(
                        transactionId: transaction.transactionId,
                        error: .system(.unexpected("購入の確認に失敗しました。"))
                    ))
            }
        }
        return .restored(results)
    }

    func resolveUnlinkedPurchaseDraft(
        festivalId: Festival.ID,
        productId: SponsorshipProductID,
        name: String,
        userRole: UserRole
    ) async throws -> SponsorshipPurchaseDraftResolutionOutcome {
        try await SponsorshipPurchaseGate.shared.withExclusiveAccess {
            try Task.checkCancellation()
            return try await performUnlinkedDraftResolution(
                festivalId: festivalId,
                productId: productId,
                name: name,
                userRole: userRole
            )
        }
    }

    private func performUnlinkedDraftResolution(
        festivalId: Festival.ID,
        productId: SponsorshipProductID,
        name: String,
        userRole: UserRole
    ) async throws -> SponsorshipPurchaseDraftResolutionOutcome {
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty else {
            throw AppError.validation(.badRequest("協賛名を入力してください。"))
        }
        let drafts = await loadPurchaseDrafts()
        let token = candidateAppAccountToken(for: productId, userRole: userRole, drafts: drafts)
        let identity = try validatedPurchaser(productId: productId, userRole: userRole, token: token)
        let match = matchUnlinkedSponsorshipDraft(
            festivalId: festivalId,
            productID: productId,
            name: normalizedName,
            ownerId: identity.ownerId,
            appAccountToken: nil,
            drafts: drafts
        )
        let draft: SponsorshipPurchaseDraft
        switch match {
        case .none: return .notFound
        case .ambiguous: return .ambiguous
        case .unique(let value): draft = value
        }
        guard draft.ownerId == identity.ownerId else { return .notFound }
        _ = try validatedPurchaser(productId: productId, userRole: userRole, token: draft.appAccountToken)
        let unfinishedTransactionIDs = await storeKitClient.unfinishedTransactions()
            .filter { $0.productId == productId.rawValue && $0.appAccountToken == draft.appAccountToken }
            .map(\.transactionId)
            .sorted()
        guard unfinishedTransactionIDs.isEmpty else {
            return .unfinishedTransactions(unfinishedTransactionIDs)
        }
        // 未完了取引がなくてもApple側で承認待ちの可能性がある。
        return .pendingOrUnknown
    }

    func loadPurchaseDrafts() async -> [SponsorshipPurchaseDraft] {
        (try? userDefaultsManager.loadSponsorshipPurchaseDrafts()) ?? []
    }

    private func recover(
        _ transaction: StoreKitTransactionInfo,
        draft: SponsorshipPurchaseDraft?,
        userRole: UserRole,
        knownLookup: PurchaseLookupResponse? = nil
    ) async throws -> SponsorshipTransactionRecoveryResult {
        let result = try await recoverSponsorshipTransaction(
            transaction,
            draft: draft,
            userRole: userRole,
            storeKitClient: storeKitClient,
            dataFetcher: dataFetcher,
            knownLookup: knownLookup
        )
        try await finishRecovery(result, transaction: transaction)
        return result
    }

    private func recover(
        _ transaction: StoreKitTransactionInfo,
        userRole: UserRole
    ) async throws -> SponsorshipTransactionRecoveryResult {
        let drafts = await loadPurchaseDrafts()
        switch matchSponsorshipTransactionDraft(transactionId: transaction.transactionId, drafts: drafts) {
        case .unique(let transactionDraft):
            return try await recover(transaction, draft: transactionDraft, userRole: userRole)
        case .ambiguous:
            return .ignored
        case .none:
            break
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

    private func validatePurchase(draft: SponsorshipPurchaseDraft) async throws {
        let availability = try await dataFetcher.fetchAvailability(festivalId: draft.festivalId)
        if let failure = validateSponsorshipAvailability(
            productID: draft.productId,
            editionId: availability.editionId,
            platinumCount: availability.platinumCount
        ) {
            throw error(for: failure)
        }

        var advertiserGrants: [SponsorshipGrantSnapshot] = []
        var silverEntitlementEditionId: Edition.ID?
        var silverEntitlementPlan: SponsorshipPlan?
        if draft.ownerId != nil {
            advertiserGrants = try await dataFetcher.fetchAdvertiserSponsorships().map {
                SponsorshipGrantSnapshot(
                    festivalId: $0.festivalId,
                    editionId: $0.sponsorship.editionId,
                    revokedAt: $0.sponsorship.revokedAt
                )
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
            silverEntitlementEditionId = entitlement.editionId
            silverEntitlementPlan = entitlement.plan
        }

        let now = Date()
        let annualContracts =
            draft.productId.purchaseMode == .annual
            ? try await loadActiveAnnualContracts(for: [draft.productId.annualProductID])
            : []

        if let failure = evaluateSponsorshipPurchaseEligibility(
            productID: draft.productId,
            festivalId: draft.festivalId,
            editionId: availability.editionId,
            platinumCount: availability.platinumCount,
            advertiserGrants: advertiserGrants,
            silverEntitlementEditionId: silverEntitlementEditionId,
            silverEntitlementPlan: silverEntitlementPlan,
            annualContracts: annualContracts,
            now: now
        ) {
            throw error(for: failure)
        }
    }

    private func error(for failure: SponsorshipPurchaseEligibilityFailure) -> AppError {
        switch failure {
        case .missingEdition:
            .be(.notFound("対象年度が設定されていません。"))
        case .platinumUnavailable:
            .be(.conflict("Platinumの募集を停止しています。"))
        case .existingSponsorship:
            .be(.conflict("この祭典では既に協賛資格があります。"))
        case .entitlementEditionChanged:
            .be(.conflict("対象年度が切り替わりました。再取得してください。"))
        case .unverifiedAnnualContract:
            .be(.conflict("既存の年額契約を確認できません。復元してから再試行してください。"))
        case .annualContractAtAnotherFestival:
            .be(.conflict("同一プランの年額契約は別の祭典で有効です。当年度購入を選択してください。"))
        case .annualContractAlreadyActive:
            .be(.conflict("このプランの年額契約は既に有効です。"))
        }
    }

    private func loadActiveAnnualContracts(
        for productIDs: Set<SponsorshipProductID>
    ) async throws -> [SponsorshipAnnualContractSnapshot] {
        let now = Date()
        let candidates = await storeKitClient.allTransactions().filter { transaction in
            guard let productID = SponsorshipProductID(rawValue: transaction.productId),
                productIDs.contains(productID), productID.purchaseMode == .annual
            else { return false }
            return isActiveSponsorshipAnnualContract(
                productID: productID.rawValue,
                candidateProductID: transaction.productId,
                expirationDate: transaction.expirationDate,
                revocationDate: transaction.revocationDate,
                now: now
            )
        }
        var contracts: [SponsorshipAnnualContractSnapshot] = []
        for transaction in candidates {
            let lookup = try await dataFetcher.lookup(signedTransactionInfo: transaction.signedTransactionInfo)
            contracts.append(
                SponsorshipAnnualContractSnapshot(
                    productID: transaction.productId,
                    festivalId: lookup.festivalId,
                    expirationDate: transaction.expirationDate,
                    revocationDate: transaction.revocationDate
                ))
        }
        return contracts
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
        try userDefaultsManager.saveSponsorshipPurchaseDrafts(drafts)
    }

    private func replaceDraft(_ draft: SponsorshipPurchaseDraft, in drafts: inout [SponsorshipPurchaseDraft]) {
        drafts = replacingSponsorshipPurchaseDraft(draft, in: drafts)
    }

    private func candidateAppAccountToken(
        for productID: SponsorshipProductID,
        userRole: UserRole,
        drafts: [SponsorshipPurchaseDraft]
    ) -> UUID {
        if productID.plan == .silver, case .guest = userRole {
            return drafts.first(where: { $0.productId == productID && $0.ownerId == nil })?.appAccountToken ?? UUID()
        }
        if case .advertiser(let advertiserId) = userRole,
            let token = UUID(uuidString: advertiserId)
        {
            return token
        }
        return UUID()
    }

    private func validatedPurchaser(
        productId: SponsorshipProductID,
        userRole: UserRole,
        token: UUID
    ) throws -> SponsorshipPurchaserIdentity {
        switch validateSponsorshipPurchaser(
            productID: productId,
            userRole: userRole,
            appAccountToken: token
        ) {
        case .success(let identity): return identity
        case .failure(.guestRequired):
            throw AppError.auth(.forbidden("Silver購入はゲストとして開始してください。"))
        case .failure(.advertiserRequired):
            throw AppError.auth(.unauthorized("広告主としてログインしてください。"))
        case .failure(.invalidAdvertiserID):
            throw AppError.validation(.badRequest("広告主IDを購入Tokenに変換できません。"))
        case .failure(.appAccountTokenMismatch):
            throw AppError.auth(.forbidden("この取引は現在の広告主のものではありません。"))
        }
    }
}

enum SponsorshipUsecaseKey: DependencyKey {
    static let liveValue: any SponsorshipUsecaseProtocol = SponsorshipUsecase()
}

private actor SponsorshipPurchaseGate {
    static let shared = SponsorshipPurchaseGate()

    private var isOccupied = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func withExclusiveAccess<T: Sendable>(
        _ operation: @escaping @Sendable () async throws -> T
    ) async rethrows -> T {
        await acquire()
        defer { release() }
        return try await operation()
    }

    private func acquire() async {
        guard isOccupied else {
            isOccupied = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        guard !waiters.isEmpty else {
            isOccupied = false
            return
        }
        waiters.removeFirst().resume()
    }
}
