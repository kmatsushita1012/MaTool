import Dependencies
import Shared

extension DependencyValues {
    var sponsorshipDataFetcher: any SponsorshipDataFetcherProtocol {
        get { self[SponsorshipDataFetcherKey.self] }
        set { self[SponsorshipDataFetcherKey.self] = newValue }
    }
}

protocol SponsorshipDataFetcherProtocol: DataFetcher {
    func fetchPublicSponsorships(festivalId: Festival.ID) async throws -> SponsorshipCreditsResponse
    func fetchAvailability(festivalId: Festival.ID) async throws -> SponsorshipAvailabilityResponse
    func fetchAdvertiserSponsorships() async throws -> [AdvertiserSponsorship]
    func fetchAdvertiserPurchases() async throws -> [PurchaseHistoryItem]
    func claim(festivalId: Festival.ID, signedTransactionInfo: String, name: String) async throws -> PurchaseResult
    func lookup(signedTransactionInfo: String) async throws -> PurchaseLookupResponse
    func fetchEntitlement(festivalId: Festival.ID, signedTransactionInfos: [String]) async throws
        -> SponsorshipEntitlementResponse
}

struct SponsorshipDataFetcher: SponsorshipDataFetcherProtocol {
    @Dependency(HTTPClientKey.self) private var client

    func fetchPublicSponsorships(festivalId: Festival.ID) async throws -> SponsorshipCreditsResponse {
        try await client.get(
            path: "/festivals/\(festivalId)/sponsorships",
            accessToken: await getToken(),
            isCache: false
        )
    }

    func fetchAvailability(festivalId: Festival.ID) async throws -> SponsorshipAvailabilityResponse {
        try await client.get(
            path: "/festivals/\(festivalId)/sponsorships/availability",
            accessToken: await getToken(),
            isCache: false
        )
    }

    func fetchAdvertiserSponsorships() async throws -> [AdvertiserSponsorship] {
        try await client.get(
            path: "/advertisers/me/sponsorships",
            accessToken: try await getRequiredToken(),
            isCache: false
        )
    }

    func fetchAdvertiserPurchases() async throws -> [PurchaseHistoryItem] {
        try await client.get(
            path: "/advertisers/me/purchases",
            accessToken: try await getRequiredToken(),
            isCache: false
        )
    }

    func claim(festivalId: Festival.ID, signedTransactionInfo: String, name: String) async throws -> PurchaseResult {
        try await client.post(
            path: "/festivals/\(festivalId)/purchases",
            body: PurchaseClaimRequest(signedTransactionInfo: signedTransactionInfo, name: name),
            accessToken: await getToken()
        )
    }

    func lookup(signedTransactionInfo: String) async throws -> PurchaseLookupResponse {
        try await client.post(
            path: "/purchases/lookup",
            body: PurchaseLookupRequest(signedTransactionInfo: signedTransactionInfo),
            accessToken: await getToken()
        )
    }

    func fetchEntitlement(
        festivalId: Festival.ID,
        signedTransactionInfos: [String]
    ) async throws -> SponsorshipEntitlementResponse {
        try await client.post(
            path: "/festivals/\(festivalId)/sponsorships/entitlement",
            body: SponsorshipEntitlementRequest(signedTransactionInfos: signedTransactionInfos),
            accessToken: await getToken()
        )
    }
}

enum SponsorshipDataFetcherKey: DependencyKey {
    static let liveValue: any SponsorshipDataFetcherProtocol = SponsorshipDataFetcher()
}
