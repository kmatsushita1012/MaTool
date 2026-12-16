import Dependencies
import Foundation
import Shared

enum SponsorshipUsecaseKey: DependencyKey {
    static let liveValue: any SponsorshipUsecaseProtocol = SponsorshipUsecase()
}

extension DependencyValues {
    var sponsorshipUsecase: any SponsorshipUsecaseProtocol {
        get { self[SponsorshipUsecaseKey.self] }
        set { self[SponsorshipUsecaseKey.self] = newValue }
    }
}

protocol SponsorshipUsecaseProtocol: Sendable {
    func publicSponsorships(festivalId: Festival.ID) async throws -> SponsorshipCreditsResponse
    func availability(festivalId: Festival.ID) async throws -> SponsorshipAvailabilityResponse
    func advertiserSponsorships(user: UserRole) async throws -> [AdvertiserSponsorship]
    func advertiserPurchases(user: UserRole) async throws -> [PurchaseHistoryItem]
}

struct SponsorshipUsecase: SponsorshipUsecaseProtocol {
    @Dependency(SponsorshipRepositoryKey.self) private var sponsorships
    @Dependency(ActiveEditionRepositoryKey.self) private var activeEditions
    @Dependency(EditionRepositoryKey.self) private var editions
    @Dependency(PurchaseRepositoryKey.self) private var purchases
    @Dependency(DistrictRepositoryKey.self) private var districts

    func publicSponsorships(festivalId: Festival.ID) async throws -> SponsorshipCreditsResponse {
        guard let edition = try await activeEdition(festivalId: festivalId) else {
            throw Error.notFound("祭典の有効年度が設定されていません。")
        }
        let publicSponsorships = try await sponsorships.query(editionId: edition.id)
            .filter { $0.revokedAt == nil }
            .map { PublicSponsorshipCredit(sponsorship: $0) }
            .sorted(by: Self.publicOrder)
        return SponsorshipCreditsResponse(festivalId: festivalId, editionId: edition.id, credits: publicSponsorships)
    }

    func availability(festivalId: Festival.ID) async throws -> SponsorshipAvailabilityResponse {
        guard let edition = try await activeEdition(festivalId: festivalId) else {
            throw Error.notFound("祭典の有効年度が設定されていません。")
        }
        let count = try await sponsorships.query(editionId: edition.id)
            .filter { $0.revokedAt == nil && $0.plan == .platinum }
            .count
        return SponsorshipAvailabilityResponse(editionId: edition.id, platinumCount: count)
    }

    func advertiserSponsorships(user: UserRole) async throws -> [AdvertiserSponsorship] {
        let effectiveUser: UserRole
        if case let .district(districtId) = user {
            effectiveUser = districtRoleOrGuest(user, district: try await districts.get(id: districtId))
        } else {
            effectiveUser = user
        }
        let ownerId: String
        switch effectiveUser {
        case let .advertiser(id) where !id.isEmpty: ownerId = id
        case .guest: throw Error.unauthorized("広告主としてログインしてください。")
        default: throw Error.forbidden("広告主としてログインしてください。")
        }

        let owned = try await sponsorships.query(ownerId: ownerId)
        var result: [AdvertiserSponsorship] = []
        for sponsorship in owned where sponsorship.revokedAt == nil {
            guard let edition = try await editions.get(id: sponsorship.editionId),
                let active = try await activeEditions.get(festivalId: edition.festivalId),
                active.editionId == edition.id
            else { continue }
            result.append(AdvertiserSponsorship(festivalId: edition.festivalId, sponsorship: sponsorship))
        }
        return result.sorted {
            if $0.festivalId != $1.festivalId { return $0.festivalId < $1.festivalId }
            return $0.sponsorship.id < $1.sponsorship.id
        }
    }

    func advertiserPurchases(user: UserRole) async throws -> [PurchaseHistoryItem] {
        let effectiveUser: UserRole
        if case let .district(districtId) = user {
            effectiveUser = districtRoleOrGuest(user, district: try await districts.get(id: districtId))
        } else {
            effectiveUser = user
        }
        let ownerId: String
        switch effectiveUser {
        case let .advertiser(id) where !id.isEmpty: ownerId = id
        case .guest: throw Error.unauthorized("広告主としてログインしてください。")
        default: throw Error.forbidden("広告主としてログインしてください。")
        }
        return try await purchases.advertiserHistory(ownerId: ownerId).filter {
            $0.festivalId != nil && $0.editionId != nil && $0.plan != nil
        }
    }

    private func activeEdition(festivalId: Festival.ID) async throws -> Edition? {
        guard let active = try await activeEditions.get(festivalId: festivalId),
            let edition = try await editions.get(id: active.editionId),
            edition.festivalId == festivalId
        else { return nil }
        return edition
    }

    private static func publicOrder(_ lhs: PublicSponsorshipCredit, _ rhs: PublicSponsorshipCredit) -> Bool {
        let rank: [SponsorshipPlan: Int] = [.platinum: 0, .gold: 1, .silver: 2]
        if rank[lhs.plan] != rank[rhs.plan] { return rank[lhs.plan, default: 3] < rank[rhs.plan, default: 3] }
        let nameOrder = lhs.name.localizedStandardCompare(rhs.name)
        if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
        return lhs.id < rhs.id
    }
}
