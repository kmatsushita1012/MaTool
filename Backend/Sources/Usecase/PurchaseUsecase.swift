import Dependencies
import Foundation
import Shared

enum PurchaseUsecaseKey: DependencyKey {
    static let liveValue: any PurchaseUsecaseProtocol = PurchaseUsecase()
}

protocol PurchaseUsecaseProtocol: Sendable {
    func credits(storeId: Store.ID, user: UserRole) async throws -> CreditAccount
    func history(storeId: Store.ID, user: UserRole) async throws -> [PurchaseHistoryItem]
    func claim(storeId: Store.ID, signedTransactionInfo: String, user: UserRole) async throws -> PurchaseResult
    func claimSponsorship(festivalId: Festival.ID, signedTransactionInfo: String, name: String, user: UserRole)
        async throws -> PurchaseResult
    func lookup(signedTransactionInfo: String, user: UserRole) async throws -> PurchaseLookupResponse
    func entitlement(festivalId: Festival.ID, signedTransactionInfos: [String], user: UserRole) async throws
        -> SponsorshipEntitlementResponse
    func applyNotification(signedPayload: String) async throws
}

struct PurchaseUsecase: PurchaseUsecaseProtocol {
    @Dependency(\.advertisingEnvironment) var advertisingEnvironment
    @Dependency(StoreRepositoryKey.self) var stores
    @Dependency(DistrictRepositoryKey.self) var districts
    @Dependency(CreditRepositoryKey.self) var creditsRepository
    @Dependency(PurchaseRepositoryKey.self) var purchases
    @Dependency(AppStoreClientKey.self) var appStore
    @Dependency(SponsorshipRepositoryKey.self) var sponsorships
    @Dependency(ActiveEditionRepositoryKey.self) var activeEditions
    @Dependency(EditionRepositoryKey.self) var editions

    func claimSponsorship(
        festivalId: Festival.ID,
        signedTransactionInfo: String,
        name: String,
        user: UserRole
    ) async throws -> PurchaseResult {
        let verified = try await appStore.verifyPurchase(signedTransactionInfo: signedTransactionInfo)
        let product = try sponsorshipProduct(for: verified)
        let advertiserUser: UserRole
        if product.plan == .silver {
            advertiserUser = user
        } else {
            advertiserUser = try await districtUserRole(user)
        }
        let ownerId = try advertiserOwnerId(for: product.plan, token: verified.appAccountToken, user: advertiserUser)
        guard verified.environment == advertisingEnvironment.appStoreEnvironment.rawValue,
            verified.revocationDate == nil
        else {
            throw Error.conflict("返金済みまたは対象外の取引です。")
        }
        let current = try await appStore.currentPurchase(
            transactionId: verified.transactionId, environment: verified.environment)
        guard current == verified, current.revocationDate == nil else {
            throw Error.conflict("Apple の現在の取引情報が一致しません。")
        }

        let existingRecord = try await purchases.get(transactionId: verified.transactionId)
        let series = try await purchases.series(originalTransactionId: verified.originalTransactionId)
        let linkedSeries = try boundSponsorshipRecords(in: series, plan: product.plan)
        if !hasConsistentSponsorshipBinding(in: linkedSeries) {
            throw Error.conflict("購入系列内で確定済みの祭典・広告主情報が一致しません。")
        }
        if let existingRecord { try validate(existingRecord, matches: verified) }
        if let existingRecord, existingRecord.refundStatus != .active {
            throw Error.conflict("返金済み取引は協賛に紐付けられません。")
        }
        if let existingRecord,
            existingRecord.editionId == nil,
            existingRecord.festivalId != nil || existingRecord.ownerId != nil
        {
            guard existingRecord.festivalId == festivalId,
                existingRecord.ownerId == ownerId,
                existingRecord.plan == product.plan
            else {
                throw Error.conflict("この取引系列は別の祭典または広告主に確定済みです。")
            }
        }
        if let existingRecord, existingRecord.editionId != nil {
            guard existingRecord.festivalId == festivalId,
                existingRecord.ownerId == ownerId,
                existingRecord.originalTransactionId == verified.originalTransactionId,
                existingRecord.plan == product.plan,
                let editionId = existingRecord.editionId
            else {
                throw Error.conflict("この取引は別の祭典または広告主に確定済みです。")
            }
            guard
                linkedSeries.allSatisfy({
                    $0.festivalId == festivalId && $0.ownerId == ownerId
                })
            else {
                throw Error.conflict("この取引系列は別の祭典または広告主に確定済みです。")
            }
            guard
                let sponsorship = try await sponsorships.query(editionId: editionId).first(where: {
                    $0.sourceTransactionIds.contains(verified.transactionId)
                })
            else {
                throw Error.conflict("確定済みの協賛資格を参照できません。")
            }
            return PurchaseResult(transactionId: verified.transactionId, sponsorship: sponsorship)
        }

        for linked in linkedSeries {
            guard linked.festivalId == festivalId,
                linked.ownerId == ownerId,
                linked.plan == product.plan
            else {
                throw Error.conflict("この取引系列は別の祭典または広告主に確定済みです。")
            }
        }
        guard let edition = try await activeEdition(festivalId: festivalId) else {
            throw Error.conflict("祭典の有効年度が設定されていません。")
        }

        let knownTransactionIds = Set(series.map(\.transactionId) + [verified.transactionId])
        let linkedName = try await sponsorshipName(in: linkedSeries)
        let currentSponsors = try await sponsorships.query(editionId: edition.id)
        let existingSponsorship = currentSponsors.first { sponsorship in
            if let ownerId { return sponsorship.ownerId == ownerId }
            return !sponsorship.sourceTransactionIds.isDisjoint(with: knownTransactionIds)
        }
        if !linkedSeries.isEmpty, linkedName == nil {
            throw Error.conflict("確定済みの購入系列に対応する協賛資格が見つかりません。")
        }
        if let existingSponsorship, existingSponsorship.plan != product.plan {
            throw Error.conflict("この祭典・年度には別プランの協賛資格が既にあります。")
        }
        let sponsorshipId = existingSponsorship?.id ?? UUID().uuidString
        let sponsorship = Sponsorship(
            id: sponsorshipId,
            editionId: edition.id,
            ownerId: ownerId,
            name: existingSponsorship?.name ?? linkedName ?? name.trimmingCharacters(in: .whitespacesAndNewlines),
            plan: product.plan,
            grantedAt: existingSponsorship?.grantedAt ?? verified.purchasedAt,
            revokedAt: nil,
            sourceTransactionIds: (existingSponsorship?.sourceTransactionIds ?? []).union([verified.transactionId]),
            revision: (existingSponsorship?.revision ?? -1) + 1
        )
        guard !sponsorship.name.isEmpty else { throw Error.badRequest("協賛名を入力してください。") }

        let record = PurchaseRecord(
            transactionId: verified.transactionId,
            originalTransactionId: verified.originalTransactionId,
            ownerId: ownerId,
            appAccountToken: verified.appAccountToken,
            festivalId: festivalId,
            editionId: edition.id,
            productId: verified.productId,
            plan: product.plan,
            purchasedAt: verified.purchasedAt,
            expiresAt: verified.expiresAt,
            environment: verified.environment,
            refundStatus: existingRecord?.refundStatus ?? .active,
            lastRefundEventSignedDate: existingRecord?.lastRefundEventSignedDate,
            refundedAt: existingRecord?.refundedAt
        )
        let history = PurchaseHistoryItem(
            transactionId: record.transactionId,
            productId: record.productId,
            purchasedAt: record.purchasedAt,
            plan: product.plan,
            festivalId: festivalId,
            editionId: edition.id
        )
        guard
            try await purchases.saveSponsorshipPurchase(
                record,
                replacing: existingRecord,
                sponsorship: sponsorship,
                replacingSponsorship: existingSponsorship,
                history: history,
                bindsTransactionSeries: linkedSeries.isEmpty
            )
        else {
            if let saved = try await purchases.get(transactionId: verified.transactionId),
                saved.festivalId == festivalId, saved.ownerId == ownerId,
                let editionId = saved.editionId,
                let savedSponsorship = try await sponsorships.query(editionId: editionId).first(where: {
                    $0.sourceTransactionIds.contains(verified.transactionId)
                })
            {
                return PurchaseResult(transactionId: verified.transactionId, sponsorship: savedSponsorship)
            }
            throw Error.conflict("購入処理が競合しました。時間をおいて再試行してください。")
        }
        return PurchaseResult(transactionId: verified.transactionId, sponsorship: sponsorship)
    }

    func lookup(signedTransactionInfo: String, user: UserRole) async throws -> PurchaseLookupResponse {
        let verified = try await appStore.verifyPurchase(signedTransactionInfo: signedTransactionInfo)
        let product = try sponsorshipProduct(for: verified)
        let advertiserUser: UserRole
        if product.plan == .silver {
            advertiserUser = user
        } else {
            advertiserUser = try await districtUserRole(user)
        }
        let expectedOwnerId = try advertiserOwnerId(
            for: product.plan, token: verified.appAccountToken, user: advertiserUser)
        let current = try await appStore.currentPurchase(
            transactionId: verified.transactionId, environment: verified.environment)
        guard current == verified, current.revocationDate == nil else {
            throw Error.conflict("Apple の現在の取引情報が一致しません。")
        }
        let record = try await purchases.get(transactionId: verified.transactionId)
        let series = try await purchases.series(originalTransactionId: verified.originalTransactionId)
        let linkedSeries = try boundSponsorshipRecords(in: series, plan: product.plan)
        if !hasConsistentSponsorshipBinding(in: linkedSeries) {
            throw Error.conflict("購入系列内で確定済みの祭典・広告主情報が一致しません。")
        }
        if let record {
            try validate(record, matches: verified)
            guard record.ownerId == nil || record.ownerId == expectedOwnerId else {
                throw Error.forbidden("この取引は別の広告主に紐付いています。")
            }
            guard record.refundStatus == .active else { throw Error.conflict("返金済み取引は復元できません。") }
        }
        if let record, record.editionId != nil {
            guard let festivalId = record.festivalId, let editionId = record.editionId,
                record.plan == product.plan,
                product.plan == .silver ? record.ownerId == nil : record.ownerId != nil,
                let sponsorship = try await sponsorships.query(editionId: editionId).first(where: {
                    $0.sourceTransactionIds.contains(verified.transactionId)
                })
            else {
                throw Error.conflict("確定済み取引の協賛資格を参照できません。")
            }
            guard record.ownerId == expectedOwnerId else {
                throw Error.forbidden("この取引は別の広告主に紐付いています。")
            }
            guard
                linkedSeries.allSatisfy({
                    $0.festivalId == festivalId && $0.ownerId == expectedOwnerId
                })
            else {
                throw Error.conflict("購入系列の確定済み協賛情報が一致しません。")
            }
            return PurchaseLookupResponse(
                festivalId: festivalId, editionId: editionId, name: sponsorship.name, isClaimed: true)
        }
        if let boundRecord = linkedSeries.first {
            guard let festivalId = boundRecord.festivalId else {
                throw Error.conflict("確定済み購入系列の祭典情報が不完全です。")
            }
            for linkedRecord in linkedSeries {
                guard linkedRecord.festivalId == festivalId,
                    linkedRecord.ownerId == expectedOwnerId,
                    linkedRecord.plan == product.plan,
                    linkedRecord.environment == verified.environment
                else {
                    throw Error.forbidden("この購入系列を復元する権限がありません。")
                }
            }
            guard boundRecord.ownerId == expectedOwnerId else {
                throw Error.forbidden("この購入系列を復元する権限がありません。")
            }
            guard let name = try await sponsorshipName(in: linkedSeries) else {
                throw Error.conflict("確定済み購入系列の協賛資格を参照できません。")
            }
            return PurchaseLookupResponse(festivalId: festivalId, editionId: nil, name: name, isClaimed: false)
        }
        return PurchaseLookupResponse(festivalId: nil, editionId: nil, name: nil, isClaimed: false)
    }

    func entitlement(
        festivalId: Festival.ID,
        signedTransactionInfos: [String],
        user: UserRole
    ) async throws -> SponsorshipEntitlementResponse {
        guard let edition = try await activeEdition(festivalId: festivalId) else {
            throw Error.notFound("祭典の有効年度が設定されていません。")
        }
        let effectiveUser = try await districtUserRole(user)
        var eligiblePlans: [SponsorshipPlan] = []
        if case .advertiser = effectiveUser {
            let ownerId = try advertiserId(effectiveUser)
            eligiblePlans.append(
                contentsOf: try await sponsorships.query(ownerId: ownerId)
                    .filter { $0.editionId == edition.id && $0.revokedAt == nil && $0.ownerId == ownerId }
                    .map(\.plan))
        } else {
            switch effectiveUser {
            case .guest, .advertiser: break
            default: throw Error.forbidden("広告主としてログインしてください。")
            }
        }

        for signedInfo in signedTransactionInfos {
            let verified = try await appStore.verifyPurchase(signedTransactionInfo: signedInfo)
            guard verified.environment == advertisingEnvironment.appStoreEnvironment.rawValue else {
                throw Error.badRequest("購入取引の環境が一致しません。")
            }
            guard let product = advertisingEnvironment.sponsorshipProducts[verified.productId], product.plan == .silver
            else { continue }
            let current = try await appStore.currentPurchase(
                transactionId: verified.transactionId, environment: verified.environment)
            guard current == verified else {
                throw Error.conflict("Apple の現在の取引情報が購入情報と一致しません。")
            }
            let individualRecord = try await purchases.get(transactionId: verified.transactionId)
            if let individualRecord { try validate(individualRecord, matches: verified) }
            var series = try await purchases.series(originalTransactionId: verified.originalTransactionId)
            if let individualRecord, !series.contains(where: { $0.transactionId == individualRecord.transactionId }) {
                series.append(individualRecord)
            }
            let linkedSeries = try boundSponsorshipRecords(in: series, plan: .silver)
            guard let firstLinked = linkedSeries.first else { continue }
            guard
                linkedSeries.allSatisfy({
                    $0.festivalId == firstLinked.festivalId
                        && $0.ownerId == nil
                        && $0.environment == firstLinked.environment
                })
            else {
                throw Error.conflict("購入系列内で確定済みの祭典・広告主情報が一致しません。")
            }
            guard firstLinked.festivalId == festivalId else { continue }

            let seriesTransactionIds = Set(series.map(\.transactionId))
            let matchingSponsorships = try await sponsorships.query(editionId: edition.id).filter {
                $0.ownerId == nil
                    && $0.revokedAt == nil
                    && $0.plan == .silver
                    && !$0.sourceTransactionIds.isDisjoint(with: seriesTransactionIds)
            }
            for sponsorship in matchingSponsorships {
                var activeSources = sponsorship.sourceTransactionIds.intersection(seriesTransactionIds)
                if current.revocationDate != nil {
                    activeSources.remove(verified.transactionId)
                }
                if try await hasActivePurchaseSource(transactionIds: activeSources, updatedSeries: series) {
                    eligiblePlans.append(sponsorship.plan)
                }
            }
        }
        let plan = eligiblePlans.max(by: { Self.planRank($0) < Self.planRank($1) })
        return SponsorshipEntitlementResponse(editionId: edition.id, plan: plan)
    }

    private func sponsorshipProduct(for purchase: VerifiedPurchase) throws -> AdvertisingEnvironment.SponsorshipProduct
    {
        guard let product = advertisingEnvironment.sponsorshipProducts[purchase.productId] else {
            throw Error.badRequest("協賛商品として登録されていない取引です。")
        }
        return product
    }

    private func boundSponsorshipRecords(in records: [PurchaseRecord], plan: SponsorshipPlan) throws -> [PurchaseRecord]
    {
        var bound: [PurchaseRecord] = []
        for record in records {
            let hasBindingIdentity =
                record.festivalId != nil
                || record.editionId != nil
                || record.ownerId != nil
            if !hasBindingIdentity {
                guard record.plan == nil || record.plan == plan else {
                    throw Error.conflict("購入系列内で商品プランが一致しません。")
                }
                continue
            }
            guard record.festivalId != nil,
                record.plan == plan,
                plan == .silver ? record.ownerId == nil : record.ownerId != nil
            else {
                throw Error.conflict("購入系列の確定済み協賛情報が不完全です。")
            }
            bound.append(record)
        }
        return bound
    }

    private func hasConsistentSponsorshipBinding(in records: [PurchaseRecord]) -> Bool {
        guard let first = records.first else { return true }
        for record in records.dropFirst() {
            guard record.festivalId == first.festivalId,
                record.ownerId == first.ownerId,
                record.plan == first.plan,
                record.environment == first.environment
            else { return false }
        }
        return true
    }

    private func sponsorshipName(in linkedRecords: [PurchaseRecord]) async throws -> String? {
        for record in linkedRecords.sorted(by: { $0.purchasedAt < $1.purchasedAt }) {
            guard let editionId = record.editionId else { continue }
            if let sponsorship = try await sponsorships.query(editionId: editionId)
                .first(where: { $0.sourceTransactionIds.contains(record.transactionId) })
            {
                return sponsorship.name
            }
        }
        return nil
    }

    private func hasActivePurchaseSource(
        transactionIds: Set<String>,
        updatedSeries: [PurchaseRecord]
    ) async throws -> Bool {
        let recordsByTransactionId = Dictionary(uniqueKeysWithValues: updatedSeries.map { ($0.transactionId, $0) })
        for transactionId in transactionIds {
            if let record = recordsByTransactionId[transactionId] {
                if record.refundStatus == .active { return true }
            } else if let record = try await purchases.get(transactionId: transactionId), record.refundStatus == .active
            {
                return true
            }
        }
        return false
    }

    private func advertiserOwnerId(for plan: SponsorshipPlan, token: UUID?, user: UserRole) throws -> String? {
        guard plan != .silver else { return nil }
        let ownerId = try advertiserId(user)
        guard let expectedToken = UUID(uuidString: ownerId), token == expectedToken else {
            throw Error.forbidden("広告主の認証情報と App Store の appAccountToken が一致しません。")
        }
        return ownerId
    }

    private func activeEdition(festivalId: Festival.ID) async throws -> Edition? {
        guard let active = try await activeEditions.get(festivalId: festivalId),
            let edition = try await editions.get(id: active.editionId),
            edition.festivalId == festivalId
        else { return nil }
        return edition
    }

    private static func planRank(_ plan: SponsorshipPlan) -> Int {
        return switch plan {
        case .silver: 0
        case .gold: 1
        case .platinum: 2
        }
    }

    func credits(storeId: Store.ID, user: UserRole) async throws -> CreditAccount {
        let effectiveUser = try await districtUserRole(user)
        let ownerId = try advertiserId(effectiveUser)
        guard try await stores.getOwned(id: storeId, ownerId: ownerId) != nil else {
            throw Error.notFound("指定された店舗が見つかりません。")
        }
        guard let account = try await creditsRepository.get(storeId: storeId) else {
            throw Error.notFound("Credit 残高が見つかりません。")
        }
        return account
    }

    func history(storeId: Store.ID, user: UserRole) async throws -> [PurchaseHistoryItem] {
        let effectiveUser = try await districtUserRole(user)
        let ownerId = try advertiserId(effectiveUser)
        guard try await stores.getOwned(id: storeId, ownerId: ownerId) != nil else {
            throw Error.notFound("指定された店舗が見つかりません。")
        }
        return try await purchases.history(storeId: storeId)
    }

    func claim(storeId: Store.ID, signedTransactionInfo: String, user: UserRole) async throws -> PurchaseResult {
        let effectiveUser = try await districtUserRole(user)
        let ownerId = try advertiserId(effectiveUser)
        guard let store = try await stores.getOwned(id: storeId, ownerId: ownerId) else {
            throw Error.notFound("指定された店舗が見つかりません。")
        }
        let verified = try await appStore.verifyPurchase(signedTransactionInfo: signedTransactionInfo)
        guard verified.appAccountToken == store.purchaseAccountToken else {
            throw Error.forbidden("購入取引と店舗の購入 token が一致しません。")
        }
        let config = advertisingEnvironment
        guard verified.environment == config.appStoreEnvironment.rawValue,
            let amount = config.productCredits[verified.productId]
        else {
            throw Error.badRequest("対象外の商品または環境の取引です。")
        }

        for _ in 0..<5 {
            let old = try await purchases.get(transactionId: verified.transactionId)
            if let old {
                try validate(old, matches: verified, store: store)
                if old.creditGranted {
                    guard let account = try await creditsRepository.get(storeId: storeId) else {
                        throw Error.notFound("Credit 残高が見つかりません。")
                    }
                    return PurchaseResult(
                        transactionId: old.transactionId, creditedAmount: old.creditedAmount, balance: account.balance)
                }
                guard old.refundStatus == .active else { throw Error.conflict("返金済み取引に Credit は付与できません。") }
            }

            let current = try await appStore.currentPurchase(
                transactionId: verified.transactionId, environment: verified.environment)
            guard current.transactionId == verified.transactionId,
                current.productId == verified.productId,
                current.appAccountToken == verified.appAccountToken,
                current.purchasedAt == verified.purchasedAt,
                current.environment == verified.environment,
                current.isConsumable,
                current.revocationDate == nil
            else {
                throw Error.conflict("Apple で購入取引が返金済み、または内容が一致しません。")
            }

            guard let credit = try await creditsRepository.get(storeId: storeId) else {
                throw Error.notFound("Credit 残高が見つかりません。")
            }
            let lastPurchasedAt = max(credit.lastPurchasedAt ?? .distantPast, verified.purchasedAt)
            let record = PurchaseRecord(
                transactionId: verified.transactionId,
                storeId: storeId,
                appAccountToken: verified.appAccountToken,
                productId: verified.productId,
                creditedAmount: amount,
                purchasedAt: verified.purchasedAt,
                environment: verified.environment,
                creditGranted: true,
                refundStatus: old?.refundStatus ?? .active,
                refundDeductedCredits: old?.refundDeductedCredits ?? 0,
                lastRefundEventSignedDate: old?.lastRefundEventSignedDate,
                refundedAt: old?.refundedAt
            )
            if try await purchases.grant(
                record, replacing: old, credit: credit, newBalance: credit.balance + amount,
                newLastPurchasedAt: lastPurchasedAt)
            {
                return PurchaseResult(
                    transactionId: verified.transactionId, creditedAmount: amount, balance: credit.balance + amount)
            }
        }
        throw Error.conflict("購入処理が競合しました。時間をおいて再試行してください。")
    }

    func applyNotification(signedPayload: String) async throws {
        let notification = try await appStore.verifyNotification(signedPayload: signedPayload)
        guard notification.type != .other, let verified = notification.purchase else { return }
        guard verified.environment == advertisingEnvironment.appStoreEnvironment.rawValue else {
            throw Error.badRequest("Apple 通知の取引環境が一致しません。")
        }
        if advertisingEnvironment.sponsorshipProducts[verified.productId] != nil {
            try await applySponsorshipNotification(notification, purchase: verified)
            return
        }
        guard verified.isConsumable,
            let amount = advertisingEnvironment.productCredits[verified.productId]
        else { return }
        let refundStatus: PurchaseRefundStatus = notification.type == .refund ? .refunded : .active

        for _ in 0..<5 {
            guard let old = try await purchases.get(transactionId: verified.transactionId) else {
                let marker = PurchaseRecord(
                    transactionId: verified.transactionId,
                    storeId: nil,
                    appAccountToken: verified.appAccountToken,
                    productId: verified.productId,
                    creditedAmount: amount,
                    purchasedAt: verified.purchasedAt,
                    environment: verified.environment,
                    creditGranted: false,
                    refundStatus: refundStatus,
                    refundDeductedCredits: 0,
                    lastRefundEventSignedDate: notification.signedDate,
                    refundedAt: refundStatus == .refunded ? verified.revocationDate ?? notification.signedDate : nil
                )
                if try await purchases.createRefundMarker(marker) { return }
                continue
            }

            try validate(old, matches: verified)
            if let previousEventDate = old.lastRefundEventSignedDate,
                notification.signedDate <= previousEventDate
            {
                return
            }

            var updated = PurchaseRecord(
                transactionId: old.transactionId,
                storeId: old.storeId,
                appAccountToken: old.appAccountToken,
                productId: old.productId,
                creditedAmount: old.creditedAmount,
                purchasedAt: old.purchasedAt,
                environment: old.environment,
                creditGranted: old.creditGranted,
                refundStatus: refundStatus,
                refundDeductedCredits: old.refundDeductedCredits,
                lastRefundEventSignedDate: notification.signedDate,
                refundedAt: refundStatus == .refunded ? verified.revocationDate ?? notification.signedDate : nil
            )

            var account: CreditAccount?
            var newBalance: Int?
            if old.creditGranted, old.refundStatus != refundStatus {
                guard let storeId = old.storeId,
                    let credit = try await creditsRepository.get(storeId: storeId)
                else {
                    throw Error.internalServerError("購入済み Credit の店舗残高を取得できません。")
                }
                account = credit
                if refundStatus == .refunded {
                    let deduction = min(max(0, old.creditedAmount), credit.balance)
                    updated.refundDeductedCredits = deduction
                    newBalance = credit.balance - deduction
                } else {
                    newBalance = credit.balance + max(0, old.refundDeductedCredits)
                    updated.refundDeductedCredits = 0
                }
            }

            if try await purchases.applyNotification(updated, replacing: old, credit: account, newBalance: newBalance) {
                return
            }
        }
        throw Error.conflict("返金通知の処理が競合しました。")
    }

    private func applySponsorshipNotification(
        _ notification: VerifiedPurchaseNotification,
        purchase verified: VerifiedPurchase
    ) async throws {
        guard let product = advertisingEnvironment.sponsorshipProducts[verified.productId] else { return }
        for _ in 0..<5 {
            let old = try await purchases.get(transactionId: verified.transactionId)
            let series = try await purchases.series(originalTransactionId: verified.originalTransactionId)
            let isRefundEvent = notification.type == .refund || notification.type == .refundReversed
            if let old {
                guard old.originalTransactionId == verified.originalTransactionId,
                    old.productId == verified.productId,
                    old.purchasedAt == verified.purchasedAt,
                    old.environment == verified.environment,
                    old.appAccountToken == nil || verified.appAccountToken == nil
                        || old.appAccountToken == verified.appAccountToken
                else {
                    throw Error.conflict("Apple 通知と購入台帳の取引情報が一致しません。")
                }
                if isRefundEvent,
                    let previousDate = old.lastRefundEventSignedDate,
                    notification.signedDate <= previousDate
                {
                    return
                }
                guard old.plan == nil || old.plan == product.plan else {
                    throw Error.conflict("Apple 通知と購入台帳の協賛プランが一致しません。")
                }
                if old.festivalId != nil || old.editionId != nil || old.ownerId != nil {
                    guard old.festivalId != nil,
                        old.plan == product.plan,
                        product.plan == .silver ? old.ownerId == nil : old.ownerId != nil
                    else {
                        throw Error.conflict("購入台帳の確定済み協賛情報が不完全です。")
                    }
                }
            }

            let linkedSeries = try boundSponsorshipRecords(in: series, plan: product.plan)
            let linked = linkedSeries.first
            for linkedRecord in linkedSeries {
                guard linkedRecord.festivalId == linked?.festivalId,
                    linkedRecord.ownerId == linked?.ownerId,
                    linkedRecord.plan == product.plan,
                    linkedRecord.environment == linked?.environment
                else {
                    throw Error.conflict("購入系列内で確定済みの祭典・広告主情報が一致しません。")
                }
            }
            if let old, let linked,
                old.festivalId != nil || old.ownerId != nil,
                old.festivalId != linked.festivalId || old.ownerId != linked.ownerId
            {
                throw Error.conflict("購入系列内で確定済みの祭典・広告主情報が一致しません。")
            }
            if let linked {
                guard linked.festivalId != nil,
                    linked.plan == product.plan,
                    product.plan == .silver ? linked.ownerId == nil : linked.ownerId != nil
                else {
                    throw Error.conflict("Apple 通知の取引系列が確定済みの広告主情報と一致しません。")
                }
            }
            let festivalId = old?.festivalId ?? linked?.festivalId
            let editionId = old?.editionId
            let ownerId = old?.ownerId ?? linked?.ownerId
            let plan = old?.plan ?? linked?.plan ?? product.plan

            var refundStatus = old?.refundStatus ?? .active
            switch notification.type {
            case .refund: refundStatus = .refunded
            case .refundReversed: refundStatus = .active
            case .subscribed, .didRenew, .other: break
            }
            let lastRefundEventSignedDate = isRefundEvent ? notification.signedDate : old?.lastRefundEventSignedDate
            let refundedAt: Date?
            switch notification.type {
            case .refund:
                refundedAt = verified.revocationDate ?? notification.signedDate
            case .refundReversed:
                refundedAt = nil
            case .subscribed, .didRenew, .other:
                refundedAt = old?.refundedAt
            }
            let updated = PurchaseRecord(
                transactionId: verified.transactionId,
                originalTransactionId: verified.originalTransactionId,
                ownerId: ownerId,
                appAccountToken: verified.appAccountToken ?? old?.appAccountToken ?? linked?.appAccountToken,
                festivalId: festivalId,
                editionId: editionId,
                productId: verified.productId,
                plan: plan,
                purchasedAt: verified.purchasedAt,
                expiresAt: verified.expiresAt,
                environment: verified.environment,
                refundStatus: refundStatus,
                lastRefundEventSignedDate: lastRefundEventSignedDate,
                refundedAt: refundedAt
            )

            if linked != nil,
                editionId == nil,
                product.kind == .annual,
                notification.type == .subscribed || notification.type == .didRenew
                    || notification.type == .refundReversed,
                updated.refundStatus == .active,
                verified.revocationDate == nil,
                let festivalId,
                let name = try await sponsorshipName(in: linkedSeries)
            {
                guard let edition = try await activeEdition(festivalId: festivalId) else {
                    if try await purchases.saveSponsorshipNotification(
                        updated,
                        replacing: old,
                        expectedPurchaseSources: series.filter { $0.transactionId != verified.transactionId },
                        expectedSponsorships: [],
                        sponsorships: []
                    ) {
                        return
                    }
                    continue
                }
                let knownTransactionIds = Set(series.map(\.transactionId) + [verified.transactionId])
                let currentSponsors = try await sponsorships.query(editionId: edition.id)
                let existingSponsorship = currentSponsors.first { sponsorship in
                    if let ownerId { return sponsorship.ownerId == ownerId }
                    return !sponsorship.sourceTransactionIds.isDisjoint(with: knownTransactionIds)
                }
                if let existingSponsorship, existingSponsorship.plan != product.plan {
                    throw Error.conflict("この祭典・年度には別プランの協賛資格が既にあります。")
                }
                let sponsorship = Sponsorship(
                    id: existingSponsorship?.id ?? UUID().uuidString,
                    editionId: edition.id,
                    ownerId: ownerId,
                    name: existingSponsorship?.name ?? name,
                    plan: product.plan,
                    grantedAt: existingSponsorship?.grantedAt ?? verified.purchasedAt,
                    revokedAt: nil,
                    sourceTransactionIds: (existingSponsorship?.sourceTransactionIds ?? []).union([
                        verified.transactionId
                    ]),
                    revision: (existingSponsorship?.revision ?? -1) + 1
                )
                let boundPurchase = PurchaseRecord(
                    transactionId: verified.transactionId,
                    originalTransactionId: verified.originalTransactionId,
                    ownerId: ownerId,
                    appAccountToken: updated.appAccountToken,
                    festivalId: festivalId,
                    editionId: edition.id,
                    productId: verified.productId,
                    plan: product.plan,
                    purchasedAt: verified.purchasedAt,
                    expiresAt: verified.expiresAt,
                    environment: verified.environment,
                    refundStatus: updated.refundStatus,
                    lastRefundEventSignedDate: updated.lastRefundEventSignedDate,
                    refundedAt: updated.refundedAt
                )
                let history = PurchaseHistoryItem(
                    transactionId: boundPurchase.transactionId,
                    productId: boundPurchase.productId,
                    purchasedAt: boundPurchase.purchasedAt,
                    plan: product.plan,
                    festivalId: festivalId,
                    editionId: edition.id
                )
                if try await purchases.saveSponsorshipPurchase(
                    boundPurchase,
                    replacing: old,
                    sponsorship: sponsorship,
                    replacingSponsorship: existingSponsorship,
                    history: history,
                    bindsTransactionSeries: false
                ) {
                    return
                }
                continue
            }

            var expectedSponsorships: [Sponsorship] = []
            var sponsorshipUpdates: [Sponsorship] = []
            let seriesTransactionIds = Set(series.map(\.transactionId) + [verified.transactionId])
            var latestSeries = series.map { $0.transactionId == verified.transactionId ? updated : $0 }
            if !latestSeries.contains(where: { $0.transactionId == verified.transactionId }) {
                latestSeries.append(updated)
            }
            let recordedEditionIds = Set(series.compactMap(\.editionId) + (updated.editionId.map { [$0] } ?? []))
            var sponsorshipsByKey: [String: Sponsorship] = [:]
            for transactionId in seriesTransactionIds.sorted() {
                for sponsorship in try await sponsorships.query(sourceTransactionId: transactionId) {
                    sponsorshipsByKey["\(sponsorship.editionId)#\(sponsorship.id)"] = sponsorship
                }
            }
            // Also query editions referenced by PurchaseRecords so existing records
            // written before the source-reference index can still be reevaluated.
            for editionId in recordedEditionIds.sorted() {
                let editionSponsorships = try await sponsorships.query(editionId: editionId)
                for sponsorship in editionSponsorships
                where !sponsorship.sourceTransactionIds.isDisjoint(with: seriesTransactionIds) {
                    sponsorshipsByKey["\(sponsorship.editionId)#\(sponsorship.id)"] = sponsorship
                }
            }
            let linkedSponsorships = sponsorshipsByKey.keys.sorted().compactMap { sponsorshipsByKey[$0] }
            let affectedEditionIds = recordedEditionIds.union(linkedSponsorships.map(\.editionId))
            for affectedEditionId in affectedEditionIds.sorted() {
                let editionSponsorships = linkedSponsorships.filter { $0.editionId == affectedEditionId }
                let hadConfirmedTransaction =
                    series.contains { $0.editionId == affectedEditionId }
                    || old?.editionId == affectedEditionId
                if hadConfirmedTransaction, editionSponsorships.isEmpty {
                    throw Error.conflict("確定済み購入系列の協賛資格を参照できません。")
                }
                for sponsorship in editionSponsorships {
                    var sourceTransactionIds = sponsorship.sourceTransactionIds
                    if sponsorship.editionId == updated.editionId,
                        notification.type == .subscribed || notification.type == .didRenew
                            || notification.type == .refundReversed
                    {
                        sourceTransactionIds.insert(verified.transactionId)
                    }
                    let hasActiveSource = try await hasActivePurchaseSource(
                        transactionIds: sourceTransactionIds,
                        updatedSeries: latestSeries
                    )
                    let revokedAt = hasActiveSource ? nil : notification.signedDate
                    // Advance the revision even when this notification leaves the
                    // visible qualification unchanged. Competing refunds then retry
                    // against the latest set of transaction roots.
                    expectedSponsorships.append(sponsorship)
                    sponsorshipUpdates.append(
                        Sponsorship(
                            id: sponsorship.id,
                            editionId: sponsorship.editionId,
                            ownerId: sponsorship.ownerId,
                            name: sponsorship.name,
                            plan: sponsorship.plan,
                            grantedAt: sponsorship.grantedAt,
                            revokedAt: revokedAt,
                            sourceTransactionIds: sourceTransactionIds,
                            revision: sponsorship.revision + 1
                        ))
                }
            }
            if try await purchases.saveSponsorshipNotification(
                updated,
                replacing: old,
                expectedPurchaseSources: series.filter { $0.transactionId != verified.transactionId },
                expectedSponsorships: expectedSponsorships,
                sponsorships: sponsorshipUpdates
            ) {
                return
            }
        }
        throw Error.conflict("協賛通知の処理が競合しました。")
    }

    private func advertiserId(_ user: UserRole) throws -> String {
        switch user {
        case let .advertiser(id) where !id.isEmpty:
            return id
        case .guest:
            throw Error.unauthorized("広告主としてログインしてください。")
        default:
            throw Error.forbidden("広告主としてログインしてください。")
        }
    }

    private func districtUserRole(_ user: UserRole) async throws -> UserRole {
        guard case let .district(districtId) = user else { return user }
        return districtRoleOrGuest(user, district: try await districts.get(id: districtId))
    }

    private func validate(_ record: PurchaseRecord, matches purchase: VerifiedPurchase, store: Store) throws {
        try validate(record, matches: purchase)
        let storeMatches =
            record.creditGranted
            ? record.storeId == store.id
            : record.storeId == nil || record.storeId == store.id
        guard storeMatches,
            record.appAccountToken == store.purchaseAccountToken
        else {
            throw Error.conflict("この購入取引は別の店舗に紐付いています。")
        }
    }

    private func validate(_ record: PurchaseRecord, matches purchase: VerifiedPurchase) throws {
        guard record.transactionId == purchase.transactionId,
            record.productId == purchase.productId,
            record.originalTransactionId == purchase.originalTransactionId,
            record.appAccountToken == nil || purchase.appAccountToken == nil
                || record.appAccountToken == purchase.appAccountToken,
            record.purchasedAt == purchase.purchasedAt,
            record.expiresAt == purchase.expiresAt,
            record.environment == purchase.environment
        else {
            throw Error.conflict("購入台帳と Apple 取引の内容が一致しません。")
        }
        if let configuredProduct = advertisingEnvironment.sponsorshipProducts[purchase.productId],
            record.plan != configuredProduct.plan
        {
            throw Error.conflict("購入台帳の協賛プランが Apple 商品設定と一致しません。")
        }
    }
}
