import Foundation

public struct PublicSponsorshipCredit: DTO, Identifiable {
    public let id: Sponsorship.ID
    public let name: String
    public let plan: SponsorshipPlan

    public init(
        id: Sponsorship.ID,
        name: String,
        plan: SponsorshipPlan
    ) {
        self.id = id
        self.name = name
        self.plan = plan
    }

    public init(sponsorship: Sponsorship) {
        self.init(
            id: sponsorship.id,
            name: sponsorship.name,
            plan: sponsorship.plan
        )
    }
}

/// Purchase confirmation payload that returns the qualification without its
/// transaction source IDs or advertiser account ID.
public struct SponsorshipPurchaseReceipt: DTO, Identifiable {
    public let id: Sponsorship.ID
    public let editionId: Edition.ID
    public let name: String
    public let plan: SponsorshipPlan

    public init(sponsorship: Sponsorship) {
        id = sponsorship.id
        editionId = sponsorship.editionId
        name = sponsorship.name
        plan = sponsorship.plan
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
}

public struct SponsorshipAvailabilityResponse: DTO {
    public let editionId: Edition.ID
    public let platinumCount: Int

    public init(editionId: Edition.ID, platinumCount: Int) {
        self.editionId = editionId
        self.platinumCount = platinumCount
    }
}

public struct AdvertiserSponsorship: DTO {
    public let festivalId: Festival.ID
    public let sponsorship: Sponsorship

    public init(festivalId: Festival.ID, sponsorship: Sponsorship) {
        self.festivalId = festivalId
        self.sponsorship = sponsorship
    }
}

public struct SponsorshipEntitlementRequest: DTO {
    public let signedTransactionInfos: [String]

    public init(signedTransactionInfos: [String]) {
        self.signedTransactionInfos = signedTransactionInfos
    }
}

public struct SponsorshipEntitlementResponse: DTO {
    public let editionId: Edition.ID
    @NullEncodable public var plan: SponsorshipPlan?

    public init(editionId: Edition.ID, plan: SponsorshipPlan?) {
        self.editionId = editionId
        self.plan = plan
    }
}

public struct PurchaseLookupRequest: DTO {
    public let signedTransactionInfo: String

    public init(signedTransactionInfo: String) {
        self.signedTransactionInfo = signedTransactionInfo
    }
}

public struct PurchaseLookupResponse: DTO {
    @NullEncodable public var festivalId: Festival.ID?
    @NullEncodable public var editionId: Edition.ID?
    @NullEncodable public var name: String?
    public let isClaimed: Bool

    public init(
        festivalId: Festival.ID?,
        editionId: Edition.ID?,
        name: String?,
        isClaimed: Bool
    ) {
        self.festivalId = festivalId
        self.editionId = editionId
        self.name = name
        self.isClaimed = isClaimed
    }
}
