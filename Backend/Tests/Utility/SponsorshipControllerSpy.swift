import Shared
@testable import Backend

final class SponsorshipUsecaseSpy: SponsorshipUsecaseProtocol, @unchecked Sendable {
    init(
        publicResult: SponsorshipCreditsResponse = .init(
            festivalId: "festival-1", editionId: "edition-2026", credits: []),
        availabilityResult: SponsorshipAvailabilityResponse = .init(editionId: "edition-2026", platinumCount: 0),
        advertiserSponsorshipsResult: [AdvertiserSponsorship] = [],
        advertiserPurchasesResult: [PurchaseHistoryItem] = []
    ) {
        self.publicResult = publicResult
        self.availabilityResult = availabilityResult
        self.advertiserSponsorshipsResult = advertiserSponsorshipsResult
        self.advertiserPurchasesResult = advertiserPurchasesResult
    }

    private let publicResult: SponsorshipCreditsResponse
    private let availabilityResult: SponsorshipAvailabilityResponse
    private let advertiserSponsorshipsResult: [AdvertiserSponsorship]
    private let advertiserPurchasesResult: [PurchaseHistoryItem]
    private(set) var publicFestivalIds: [Festival.ID] = []
    private(set) var availabilityFestivalIds: [Festival.ID] = []
    private(set) var sponsorshipUsers: [UserRole] = []
    private(set) var purchaseUsers: [UserRole] = []

    func publicSponsorships(festivalId: Festival.ID) async throws -> SponsorshipCreditsResponse {
        publicFestivalIds.append(festivalId)
        return publicResult
    }

    func availability(festivalId: Festival.ID) async throws -> SponsorshipAvailabilityResponse {
        availabilityFestivalIds.append(festivalId)
        return availabilityResult
    }

    func advertiserSponsorships(user: UserRole) async throws -> [AdvertiserSponsorship] {
        sponsorshipUsers.append(user)
        return advertiserSponsorshipsResult
    }

    func advertiserPurchases(user: UserRole) async throws -> [PurchaseHistoryItem] {
        purchaseUsers.append(user)
        return advertiserPurchasesResult
    }
}
