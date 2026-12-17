import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct SponsorshipDataFetcherTests {
    @Test("公開協賛一覧は祭典別の非キャッシュGETを使う")
    func fetchesPublicSponsorships() async throws {
        let response = SponsorshipCreditsResponse(festivalId: "festival", editionId: "edition", credits: [])
        let client = try RecordingHTTPClientSpy(response: response)
        let result = try await withDependencies {
            $0[HTTPClientKey.self] = client
            $0.authProvider = tokenProvidingAuthProvider()
        } operation: {
            try await SponsorshipDataFetcher().fetchPublicSponsorships(festivalId: "festival")
        }

        #expect(result == response)
        let call = try #require(await client.calls().first)
        #expect(call.path == "/festivals/festival/sponsorships")
        #expect(call.method == "GET")
        #expect(call.accessToken == "unit-test-access-token")
        #expect(!call.isCache)
    }

    @Test("募集状況と広告主向け読取は確定した共通API経路を使う")
    func usesAvailabilityAndAdvertiserReadPaths() async throws {
        let availability = SponsorshipAvailabilityResponse(editionId: "edition", platinumCount: 19)
        let availabilityClient = try RecordingHTTPClientSpy(response: availability)
        let actualAvailability = try await withDependencies {
            $0[HTTPClientKey.self] = availabilityClient
            $0.authProvider = tokenProvidingAuthProvider()
        } operation: {
            try await SponsorshipDataFetcher().fetchAvailability(festivalId: "festival")
        }
        #expect(actualAvailability.platinumCount == 19)
        #expect(await availabilityClient.calls().first?.path == "/festivals/festival/sponsorships/availability")

        let sponsorships: [AdvertiserSponsorship] = []
        let sponsorshipsClient = try RecordingHTTPClientSpy(response: sponsorships)
        _ = try await withDependencies {
            $0[HTTPClientKey.self] = sponsorshipsClient
            $0.authProvider = tokenProvidingAuthProvider()
        } operation: {
            try await SponsorshipDataFetcher().fetchAdvertiserSponsorships()
        }
        #expect(await sponsorshipsClient.calls().first?.path == "/advertisers/me/sponsorships")
        #expect(await sponsorshipsClient.calls().first?.accessToken == "unit-test-access-token")

        let history: [PurchaseHistoryItem] = []
        let historyClient = try RecordingHTTPClientSpy(response: history)
        _ = try await withDependencies {
            $0[HTTPClientKey.self] = historyClient
            $0.authProvider = tokenProvidingAuthProvider()
        } operation: {
            try await SponsorshipDataFetcher().fetchAdvertiserPurchases()
        }
        #expect(await historyClient.calls().first?.path == "/advertisers/me/purchases")
        #expect(await historyClient.calls().first?.accessToken == "unit-test-access-token")
    }

    @Test("購入確定は祭典・掲載名・署名済み取引を送信する")
    func claimsSignedTransactionWithName() async throws {
        let response = purchaseResult()
        let client = try RecordingHTTPClientSpy(response: response)
        let result = try await withDependencies {
            $0[HTTPClientKey.self] = client
            $0.authProvider = tokenProvidingAuthProvider()
        } operation: {
            try await SponsorshipDataFetcher().claim(
                festivalId: "festival", signedTransactionInfo: "signed-jws", name: "Sponsor"
            )
        }

        #expect(result == response)
        let call = try #require(await client.calls().first)
        #expect(call.path == "/festivals/festival/purchases")
        #expect(call.method == "POST")
        #expect(call.accessToken == "unit-test-access-token")
        let body = try #require(call.body)
        let decoded = try JSONDecoder().decode(PurchaseClaimRequest.self, from: body)
        #expect(decoded.signedTransactionInfo == "signed-jws")
        #expect(decoded.name == "Sponsor")
    }

    @Test("復元照会とSilver資格照会は署名済み取引を認証付きPOSTする")
    func looksUpTransactionsAndEntitlement() async throws {
        let lookupResponse = PurchaseLookupResponse(
            festivalId: "festival", editionId: "edition", name: "Sponsor", isClaimed: true
        )
        let lookupClient = try RecordingHTTPClientSpy(response: lookupResponse)
        let lookup = try await withDependencies {
            $0[HTTPClientKey.self] = lookupClient
            $0.authProvider = tokenProvidingAuthProvider()
        } operation: {
            try await SponsorshipDataFetcher().lookup(signedTransactionInfo: "lookup-jws")
        }
        #expect(lookup == lookupResponse)
        let lookupCall = try #require(await lookupClient.calls().first)
        #expect(lookupCall.path == "/purchases/lookup")
        #expect(lookupCall.method == "POST")
        #expect(
            try JSONDecoder().decode(PurchaseLookupRequest.self, from: #require(lookupCall.body)).signedTransactionInfo
                == "lookup-jws")

        let entitlement = SponsorshipEntitlementResponse(editionId: "edition", plan: .silver)
        let entitlementClient = try RecordingHTTPClientSpy(response: entitlement)
        let actualEntitlement = try await withDependencies {
            $0[HTTPClientKey.self] = entitlementClient
            $0.authProvider = tokenProvidingAuthProvider()
        } operation: {
            try await SponsorshipDataFetcher().fetchEntitlement(
                festivalId: "festival", signedTransactionInfos: ["silver-jws"]
            )
        }
        #expect(actualEntitlement.plan == .silver)
        let entitlementCall = try #require(await entitlementClient.calls().first)
        #expect(entitlementCall.path == "/festivals/festival/sponsorships/entitlement")
        #expect(
            try JSONDecoder().decode(SponsorshipEntitlementRequest.self, from: #require(entitlementCall.body))
                .signedTransactionInfos == ["silver-jws"])
    }

    @Test("広告主向け読取では認証Token取得失敗時にHTTPを呼ばない")
    func rejectsAdvertiserReadWithoutAccessToken() async {
        let client = RecordingHTTPClientSpy(responseJSON: "[]")
        var auth = AuthProviderSpy().client
        auth.getTokens = { throw SpyInvocationError.unexpected("expired") }

        await #expect(throws: SpyInvocationError.self) {
            try await withDependencies {
                $0[HTTPClientKey.self] = client
                $0.authProvider = auth
            } operation: {
                try await SponsorshipDataFetcher().fetchAdvertiserSponsorships()
            }
        }
        #expect(await client.calls().isEmpty)
    }
}

private func purchaseResult() -> PurchaseResult {
    PurchaseResult(
        transactionId: "transaction",
        sponsorship: Sponsorship(
            id: "sponsorship", editionId: "edition", name: "Sponsor", plan: .gold, grantedAt: .distantPast
        ))
}
