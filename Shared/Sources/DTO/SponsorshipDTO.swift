import Foundation

public struct PublicSponsorshipCredit: DTO, Identifiable {
    public let id: Sponsorship.ID
    public let name: String
    public let plan: SponsorshipPlan
    @NullEncodable public var storeId: Store.ID?

    public init(
        id: Sponsorship.ID,
        name: String,
        plan: SponsorshipPlan,
        storeId: Store.ID? = nil
    ) {
        self.id = id
        self.name = name
        self.plan = plan
        self.storeId = storeId
    }

    public init(sponsorship: Sponsorship) {
        self.init(
            id: sponsorship.id,
            name: sponsorship.name,
            plan: sponsorship.plan,
            storeId: sponsorship.storeId
        )
    }
}

public struct SponsorshipCreditsResponse: DTO {
    public let festivalId: Festival.ID
    public let editionId: Edition.ID
    public let credits: [PublicSponsorshipCredit]

    public init(
        festivalId: Festival.ID,
        editionId: Edition.ID,
        credits: [PublicSponsorshipCredit]
    ) {
        self.festivalId = festivalId
        self.editionId = editionId
        self.credits = credits
    }

    public init(
        festivalId: Festival.ID,
        editionId: Edition.ID,
        sponsorships: [PublicSponsorshipCredit]
    ) {
        self.init(festivalId: festivalId, editionId: editionId, credits: sponsorships)
    }

    public var sponsorships: [PublicSponsorshipCredit] { credits }
}
