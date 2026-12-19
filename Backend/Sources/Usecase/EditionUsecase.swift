import Dependencies
import Foundation
import Shared

enum EditionUsecaseKey: DependencyKey {
    static let liveValue: EditionUsecaseProtocol = EditionUsecase()
}

protocol EditionUsecaseProtocol: Sendable {
    func query(festivalId: Festival.ID, user: UserRole) async throws -> EditionListResponse
    func create(festivalId: Festival.ID, year: Int, user: UserRole) async throws -> EditionPack
    func get(festivalId: Festival.ID, year: Int, user: UserRole) async throws -> EditionPack
    func put(festivalId: Festival.ID, year: Int, pack: EditionPack, user: UserRole) async throws -> EditionPack
    func putActive(festivalId: Festival.ID, editionId: Edition.ID, user: UserRole) async throws -> ActiveEdition
    func delete(festivalId: Festival.ID, year: Int, user: UserRole) async throws
}

struct EditionUsecase: EditionUsecaseProtocol {
    @Dependency(FestivalRepositoryKey.self) var festivalRepository
    @Dependency(EditionRepositoryKey.self) var editionRepository
    @Dependency(ActiveEditionRepositoryKey.self) var activeEditionRepository
    @Dependency(PeriodRepositoryKey.self) var periodRepository
    @Dependency(DistrictRepositoryKey.self) var districtRepository
    @Dependency(RouteRepositoryKey.self) var routeRepository
    @Dependency(PointRepositoryKey.self) var pointRepository
    @Dependency(PassageRepositoryKey.self) var passageRepository
    @Dependency(ImpressionRepositoryKey.self) var impressionRepository
    @Dependency(SponsorshipRepositoryKey.self) var sponsorshipRepository
    @Dependency(PurchaseRepositoryKey.self) var purchaseRepository
    @Dependency(AppStoreClientKey.self) var appStoreClient
    @Dependency(StoreRepositoryKey.self) var storeRepository
    @Dependency(ImageStorageClientKey.self) var imageStorageClient
    @Dependency(\.advertisingEnvironment) var advertisingEnvironment

    func query(festivalId: Festival.ID, user: UserRole) async throws -> EditionListResponse {
        try await authorize(festivalId: festivalId, user: user)
        try await requireFestival(festivalId)

        async let editionsTask = editionRepository.query(by: festivalId)
        async let activeEditionTask = activeEditionRepository.get(festivalId: festivalId)
        let (editions, activeEdition) = try await (editionsTask, activeEditionTask)
        let sortedEditions = editions.sorted { $0.year < $1.year }

        if let activeEdition,
            activeEdition.festivalId != festivalId
                || !sortedEditions.contains(where: { $0.id == activeEdition.editionId })
        {
            throw Error.internalServerError("有効Editionの参照が不正です。")
        }

        return EditionListResponse(editions: sortedEditions, activeEditionId: activeEdition?.editionId)
    }

    func create(festivalId: Festival.ID, year: Int, user: UserRole) async throws -> EditionPack {
        try await authorize(festivalId: festivalId, user: user)
        try await requireFestival(festivalId)
        try validate(year: year)
        guard try await editionRepository.get(festivalId: festivalId, year: year) == nil else {
            throw Error.conflict("この祭典には同じ年度のEditionがすでに存在します。")
        }

        let edition = Edition(id: UUID().uuidString, festivalId: festivalId, year: year)
        _ = try await editionRepository.post(edition)
        return EditionPack(edition: edition, periods: [])
    }

    func get(festivalId: Festival.ID, year: Int, user: UserRole) async throws -> EditionPack {
        try await authorize(festivalId: festivalId, user: user)
        try await requireFestival(festivalId)
        try validate(year: year)
        guard let edition = try await editionRepository.get(festivalId: festivalId, year: year) else {
            throw Error.notFound("指定されたEditionが見つかりません。")
        }
        return try await pack(for: edition)
    }

    func put(festivalId: Festival.ID, year: Int, pack: EditionPack, user: UserRole) async throws -> EditionPack {
        try await authorize(festivalId: festivalId, user: user)
        try await requireFestival(festivalId)
        try validate(year: year)

        guard let edition = try await editionRepository.get(festivalId: festivalId, year: year) else {
            throw Error.notFound("指定されたEditionが見つかりません。")
        }
        guard pack.edition.id == edition.id,
            pack.edition.festivalId == festivalId,
            pack.edition.year == year
        else {
            throw Error.badRequest("URLと送信されたEditionの情報が一致しません。")
        }
        return try await withEditionWriteLocks(editions: [edition], editionRepository: editionRepository) {
            try await self.validate(periods: pack.periods, edition: edition)
            let currentPeriods = try await periodRepository.query(byEditionId: edition.id)
            let requestedIds = Set(pack.periods.map(\.id))
            let removedPeriods = currentPeriods.filter { !requestedIds.contains($0.id) }
            if !removedPeriods.isEmpty {
                try await deleteRoutes(
                    for: removedPeriods,
                    editionId: edition.id,
                    festivalId: festivalId,
                    districtRepository: districtRepository,
                    routeRepository: routeRepository,
                    pointRepository: pointRepository,
                    passageRepository: passageRepository
                )
                for period in removedPeriods {
                    try await periodRepository.delete(id: period.id, expectedEditionId: edition.id)
                }
            }

            for period in pack.periods {
                _ = try await periodRepository.put(period)
            }

            return try await self.pack(for: edition)
        }
    }

    func delete(festivalId: Festival.ID, year: Int, user: UserRole) async throws {
        try await authorize(festivalId: festivalId, user: user)
        try await requireFestival(festivalId)
        try validate(year: year)
        guard let edition = try await editionRepository.get(festivalId: festivalId, year: year) else {
            throw Error.notFound("指定されたEditionが見つかりません。")
        }

        let lock = try await editionRepository.acquireWriteLock(
            festivalId: festivalId,
            year: year,
            expectedEditionId: edition.id,
            forDeletion: true
        )
        do {
            try await activeEditionRepository.delete(festivalId: festivalId, expectedEditionId: edition.id)
            let periods = try await periodRepository.query(byEditionId: edition.id)
            try await deleteRoutes(
                for: periods,
                editionId: edition.id,
                festivalId: festivalId,
                districtRepository: districtRepository,
                routeRepository: routeRepository,
                pointRepository: pointRepository,
                passageRepository: passageRepository
            )
            for period in periods {
                try await periodRepository.delete(id: period.id, expectedEditionId: edition.id)
            }
            try await editionRepository.delete(
                festivalId: festivalId,
                year: year,
                expectedEditionId: edition.id,
                lock: lock
            )
        } catch {
            try? await editionRepository.releaseWriteLock(lock, festivalId: festivalId, year: year)
            throw error
        }
    }

    func putActive(festivalId: Festival.ID, editionId: Edition.ID, user: UserRole) async throws -> ActiveEdition {
        try await authorize(festivalId: festivalId, user: user)
        try await requireFestival(festivalId)
        guard let edition = try await editionRepository.get(id: editionId), edition.festivalId == festivalId else {
            throw Error.notFound("指定されたEditionが見つかりません。")
        }

        let previousActiveEdition = try await activeEditionRepository.get(festivalId: festivalId)
        let previousEdition: Edition?
        if let previousActiveEdition {
            guard previousActiveEdition.festivalId == festivalId,
                let previous = try await editionRepository.get(id: previousActiveEdition.editionId),
                previous.festivalId == festivalId
            else {
                throw Error.internalServerError("有効Editionの参照が不正です。")
            }
            previousEdition = previous
        } else {
            previousEdition = nil
        }

        return try await withEditionWriteLocks(
            editions: [edition] + (previousEdition.map { [$0] } ?? []),
            editionRepository: editionRepository
        ) {
            let currentActiveEdition = try await activeEditionRepository.get(festivalId: festivalId)
            guard currentActiveEdition?.editionId == previousActiveEdition?.editionId else {
                throw Error.conflict("有効Editionが別の操作で変更されました。")
            }

            let switchingAt = Date.now
            if let previousEdition, previousEdition.id != edition.id {
                try await carryForwardAnnualSponsorships(from: previousEdition, to: edition, at: switchingAt)
            }

            let activeEdition = ActiveEdition(festivalId: festivalId, editionId: edition.id)
            let saved = try await activeEditionRepository.put(
                activeEdition,
                replacingEditionId: previousActiveEdition?.editionId
            )
            try await deleteOldEditionImpressions(festivalId: festivalId, targetEdition: edition)
            try await removeExpiredStoreImages(festivalId: festivalId, edition: edition, at: switchingAt)
            return saved
        }
    }

    private func deleteOldEditionImpressions(festivalId: Festival.ID, targetEdition: Edition) async throws {
        let editions = try await editionRepository.query(by: festivalId)
        for oldEdition in editions where oldEdition.festivalId == festivalId && oldEdition.year < targetEdition.year {
            try await impressionRepository.delete(editionId: oldEdition.id)
        }
    }

    private func carryForwardAnnualSponsorships(from sourceEdition: Edition, to targetEdition: Edition, at now: Date)
        async throws
    {
        let sourceSponsorships = try await sponsorshipRepository.query(editionId: sourceEdition.id)
        let targetSponsorships = try await sponsorshipRepository.query(editionId: targetEdition.id)
        var candidates: [SponsorshipCarryForwardKey: SponsorshipCarryForward] = [:]

        for source in sourceSponsorships where source.revokedAt == nil {
            guard
                (source.plan == .silver && source.ownerId == nil)
                    || (source.plan != .silver && source.ownerId != nil)
            else { continue }
            let transactionIds = try await activeAnnualTransactions(
                for: source, festivalId: sourceEdition.festivalId, at: now)
            for transactionId in transactionIds {
                guard let record = try await purchaseRepository.get(transactionId: transactionId) else { continue }
                guard let plan = record.plan else { continue }
                let key: SponsorshipCarryForwardKey =
                    if let ownerId = source.ownerId {
                        .advertiser(ownerId)
                    } else {
                        .silver(record.originalTransactionId)
                    }
                var candidate =
                    candidates[key]
                    ?? SponsorshipCarryForward(source: source, plan: plan, transactionIds: [])
                candidate.plan = Self.higherPlan(candidate.plan, plan)
                candidate.transactionIds.insert(transactionId)
                candidates[key] = candidate
            }
        }

        for (key, candidate) in candidates.sorted(by: { $0.key.sortKey < $1.key.sortKey }) {
            let existing = targetSponsorships.first { key.matches($0, source: candidate.source) }
            let carried = Sponsorship(
                id: existing?.id ?? candidate.source.id,
                editionId: targetEdition.id,
                ownerId: candidate.source.ownerId,
                name: existing?.name ?? candidate.source.name,
                plan: existing.map { Self.higherPlan($0.plan, candidate.plan) } ?? candidate.plan,
                grantedAt: existing?.grantedAt ?? candidate.source.grantedAt,
                revokedAt: nil,
                sourceTransactionIds: (existing?.sourceTransactionIds ?? []).union(candidate.transactionIds),
                revision: (existing?.revision ?? -1) + 1
            )
            try await sponsorshipRepository.put(carried)
        }
    }

    private func activeAnnualTransactions(for sponsorship: Sponsorship, festivalId: Festival.ID, at now: Date)
        async throws -> Set<String>
    {
        var recordsBySeries: [String: PurchaseRecord] = [:]
        for transactionId in sponsorship.sourceTransactionIds {
            guard let record = try await purchaseRepository.get(transactionId: transactionId),
                let product = advertisingEnvironment.sponsorshipProducts[record.productId],
                let plan = record.plan,
                product.plan == plan,
                product.kind == .annual,
                record.festivalId == festivalId,
                record.ownerId == sponsorship.ownerId,
                record.refundStatus == .active
            else { continue }
            if let prior = recordsBySeries[record.originalTransactionId],
                (prior.expiresAt ?? prior.purchasedAt) >= (record.expiresAt ?? record.purchasedAt)
            {
                continue
            }
            recordsBySeries[record.originalTransactionId] = record
        }

        var active: Set<String> = []
        for record in recordsBySeries.values {
            let currentPurchases = try await appStoreClient.activeSubscriptions(
                originalTransactionId: record.originalTransactionId,
                environment: record.environment
            )
            guard
                let current = currentPurchases.first(where: {
                    $0.originalTransactionId == record.originalTransactionId
                })
            else { continue }
            guard current.productId == record.productId,
                current.environment == record.environment,
                current.appAccountToken == record.appAccountToken,
                current.purchasedAt >= record.purchasedAt,
                !current.isConsumable,
                let entitlementExpiresAt = current.entitlementExpiresAt ?? current.expiresAt
            else {
                throw Error.internalServerError("Apple の現在の契約情報が保存済み購入記録と一致しません。")
            }
            guard current.revocationDate == nil, entitlementExpiresAt > now else { continue }
            active.insert(record.transactionId)
        }
        return active
    }

    private func removeExpiredStoreImages(festivalId: Festival.ID, edition: Edition, at now: Date) async throws {
        let stores = try await storeRepository.stores(in: festivalId)
        let qualifiedOwnerIds = Set(
            try await sponsorshipRepository.query(editionId: edition.id)
                .filter { $0.revokedAt == nil }
                .compactMap(\.ownerId))

        for ownerId in Set(stores.map(\.ownerId)).subtracting(qualifiedOwnerIds) {
            let history = try await purchaseRepository.advertiserHistory(ownerId: ownerId)
            guard
                let lastFestivalCharge =
                    history
                    .filter({ $0.festivalId == festivalId })
                    .map(\.purchasedAt)
                    .max(),
                let expirationDate = Self.oneYearAfter(lastFestivalCharge),
                expirationDate <= now
            else { continue }

            for initialStore in stores where initialStore.ownerId == ownerId {
                try await removeImagesIfStillUnqualified(
                    from: initialStore,
                    festivalId: festivalId,
                    editionId: edition.id
                )
            }
        }
    }

    private func removeImagesIfStillUnqualified(
        from initialStore: Store,
        festivalId: Festival.ID,
        editionId: Edition.ID
    ) async throws {
        let currentQualifications = try await sponsorshipRepository.query(editionId: editionId)
        guard !currentQualifications.contains(where: { $0.ownerId == initialStore.ownerId && $0.revokedAt == nil }),
            var store = try await storeRepository.get(
                id: initialStore.id,
                festivalId: festivalId,
                consistentRead: true
            ),
            store.ownerId == initialStore.ownerId,
            store.festivalId == festivalId
        else { return }

        if let imagePath = store.bannerImagePath {
            let key = try ImageObjectKey(
                target: .init(type: .store, id: store.id, variant: .banner),
                festivalId: festivalId
            ).permanent
            if Self.imagePath(imagePath, references: key) {
                try await imageStorageClient.delete(key: key)
                store.bannerImagePath = nil
                store.updatedAt = .now
                store = try await storeRepository.update(store)
            }
        }

        if let imagePath = store.interstitialImagePath {
            let latestQualifications = try await sponsorshipRepository.query(editionId: editionId)
            guard !latestQualifications.contains(where: { $0.ownerId == store.ownerId && $0.revokedAt == nil }),
                let latestStore = try await storeRepository.get(
                    id: store.id,
                    festivalId: festivalId,
                    consistentRead: true
                ),
                latestStore.ownerId == store.ownerId,
                latestStore.festivalId == festivalId,
                latestStore.interstitialImagePath == imagePath
            else { return }
            let key = try ImageObjectKey(
                target: .init(type: .store, id: store.id, variant: .interstitial),
                festivalId: festivalId
            ).permanent
            if Self.imagePath(imagePath, references: key) {
                try await imageStorageClient.delete(key: key)
                store = latestStore
                store.interstitialImagePath = nil
                store.updatedAt = .now
                _ = try await storeRepository.update(store)
            }
        }
    }

    private static func imagePath(_ path: String, references key: String) -> Bool {
        guard let components = URLComponents(string: path),
            components.scheme?.lowercased() == "https"
        else { return false }
        let encodedSuffix = "/\(key)"
        let decodedSuffix = "/\(key.removingPercentEncoding ?? key)"
        return components.percentEncodedPath.hasSuffix(encodedSuffix)
            || components.path.hasSuffix(decodedSuffix)
    }

    private static func oneYearAfter(_ date: Date) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(byAdding: .year, value: 1, to: date)
    }

    private static func higherPlan(_ lhs: SponsorshipPlan, _ rhs: SponsorshipPlan) -> SponsorshipPlan {
        let rank: [SponsorshipPlan: Int] = [.silver: 0, .gold: 1, .platinum: 2]
        return rank[lhs, default: 0] >= rank[rhs, default: 0] ? lhs : rhs
    }

    private func pack(for edition: Edition) async throws -> EditionPack {
        let periods = try await periodRepository.query(byEditionId: edition.id)
        return EditionPack(edition: edition, periods: periods)
    }

    private func requireFestival(_ festivalId: Festival.ID) async throws {
        guard try await festivalRepository.get(id: festivalId) != nil else {
            throw Error.notFound("指定された祭典が見つかりません。")
        }
    }

    private func authorize(festivalId: Festival.ID, user: UserRole) async throws {
        let effectiveUser: UserRole
        if case let .district(districtId) = user {
            effectiveUser = districtRoleOrGuest(user, district: try await districtRepository.get(id: districtId))
        } else {
            effectiveUser = user
        }
        guard case let .headquarter(id) = effectiveUser else {
            if case .guest = effectiveUser {
                throw Error.unauthorized("ログインしてください。")
            }
            throw Error.forbidden("祭典本部の権限が必要です。")
        }
        guard id == festivalId else {
            throw Error.forbidden("対象祭典の本部ユーザーのみ操作できます。")
        }
    }

    private func validate(year: Int) throws {
        guard (1...9999).contains(year) else {
            throw Error.badRequest("年度が正しくありません。")
        }
    }

    private func validate(periods: [Period], edition: Edition) async throws {
        guard Set(periods.map(\.id)).count == periods.count else {
            throw Error.badRequest("日程IDが重複しています。")
        }
        let startKeys = periods.map { period in
            "\(period.date.year)-\(period.date.month)-\(period.date.day)@\(period.start.hour):\(period.start.minute)"
        }
        guard Set(startKeys).count == startKeys.count else {
            throw Error.badRequest("同じ日時の開始時刻を持つ日程は登録できません。")
        }

        for period in periods {
            guard !period.id.isEmpty,
                period.editionId == edition.id,
                period.date.isValid,
                period.start.isValid,
                period.end.isValid,
                period.start <= period.end
            else {
                throw Error.badRequest("日程のID、所属、日時が正しくありません。")
            }
            if let existing = try await periodRepository.get(id: period.id),
                existing.editionId != edition.id
            {
                throw Error.badRequest("別のEditionに所属する日程は移動できません。")
            }
        }
    }
}

private enum SponsorshipCarryForwardKey: Hashable {
    case advertiser(String)
    case silver(String)

    var sortKey: String {
        switch self {
        case let .advertiser(ownerId): "owner:\(ownerId)"
        case let .silver(transactionId): "silver:\(transactionId)"
        }
    }

    func matches(_ target: Sponsorship, source: Sponsorship) -> Bool {
        switch self {
        case let .advertiser(ownerId):
            target.ownerId == ownerId
        case .silver:
            target.ownerId == nil
                && (target.id == source.id
                    || !target.sourceTransactionIds.isDisjoint(with: source.sourceTransactionIds))
        }
    }
}

private struct SponsorshipCarryForward {
    let source: Sponsorship
    var plan: SponsorshipPlan
    var transactionIds: Set<String>
}
