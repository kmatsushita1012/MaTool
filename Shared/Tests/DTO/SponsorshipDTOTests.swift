import Foundation
import Shared
import Testing

struct SponsorshipDTOTests {
    @Test("公開協賛DTOは決済・個人情報を含めずFestival/Edition単位で返す")
    func publicSponsorshipsDoNotExposePrivateFields() throws {
        let sponsorship = Sponsorship(
            id: "sponsorship-1",
            editionId: "edition-2027",
            ownerId: "private-owner",
            name: "店舗名",
            plan: .gold,
            grantedAt: Date(timeIntervalSince1970: 1_700_000_000),
            sourceTransactionIds: ["private-transaction"]
        )
        let response = SponsorshipCreditsResponse(
            festivalId: "festival-1",
            editionId: "edition-2027",
            credits: [PublicSponsorshipCredit(sponsorship: sponsorship)]
        )

        let data = try JSONEncoder().encode(response)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let publicSponsorship = try #require((object["credits"] as? [[String: Any]])?.first)

        #expect(object["festivalId"] as? String == "festival-1")
        #expect(object["editionId"] as? String == "edition-2027")
        #expect(publicSponsorship["id"] as? String == "sponsorship-1")
        #expect(publicSponsorship["ownerId"] == nil)
        #expect(publicSponsorship["storeId"] == nil)
        #expect(publicSponsorship["sourceTransactionIds"] == nil)
        #expect(publicSponsorship["grantedAt"] == nil)
        #expect(publicSponsorship["originalTransactionId"] == nil)
        #expect(object["sponsorships"] == nil)
        #expect(try JSONDecoder().decode(SponsorshipCreditsResponse.self, from: data) == response)
    }

    @Test("PurchaseClaimRequest は署名済み取引と掲載名を送れる")
    func purchaseClaimRequestRoundTripsName() throws {
        let request = PurchaseClaimRequest(
            signedTransactionInfo: "signed-transaction",
            name: "掲載名"
        )
        let data = try JSONEncoder().encode(request)

        #expect(try JSONDecoder().decode(PurchaseClaimRequest.self, from: data) == request)
        #expect(PurchaseClaimRequest(signedTransactionInfo: "signed-transaction").name == nil)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["festivalId"] == nil)
    }

    @Test("PurchaseResult は確定済みSponsorshipを返せる")
    func purchaseResultContainsSponsorship() throws {
        let sponsorship = Sponsorship(
            id: "sponsorship-1",
            editionId: "edition-2027",
            ownerId: "private-owner",
            name: "掲載名",
            plan: .silver,
            grantedAt: Date(timeIntervalSince1970: 1_700_000_000),
            sourceTransactionIds: ["private-transaction"]
        )
        let result = PurchaseResult(transactionId: "transaction-1", sponsorship: sponsorship)
        let data = try JSONEncoder().encode(result)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let receipt = try #require(object["sponsorship"] as? [String: Any])

        #expect(try JSONDecoder().decode(PurchaseResult.self, from: data) == result)
        #expect(result.sponsorship?.id == sponsorship.id)
        #expect(result.sponsorship?.editionId == sponsorship.editionId)
        #expect(result.sponsorship?.name == sponsorship.name)
        #expect(receipt["ownerId"] == nil)
        #expect(receipt["sourceTransactionIds"] == nil)
        #expect(!String(decoding: data, as: UTF8.self).contains("private-owner"))
        #expect(!String(decoding: data, as: UTF8.self).contains("private-transaction"))
        #expect(object["creditedAmount"] == nil)
        #expect(object["balance"] == nil)
    }

    @Test("Availability DTO はEditionとPlatinum広告主数を返す")
    func availabilityRoundTrips() throws {
        let availability = SponsorshipAvailabilityResponse(editionId: "edition-2027", platinumCount: 20)

        #expect(
            try JSONDecoder().decode(
                SponsorshipAvailabilityResponse.self,
                from: JSONEncoder().encode(availability)
            ) == availability)
    }

    @Test("広告主本人向けDTOはFestivalと年度資格を組で返す")
    func advertiserSponsorshipRoundTrips() throws {
        let sponsorship = Sponsorship(
            id: "opaque-sponsorship-id",
            editionId: "edition-2027",
            ownerId: "private-owner",
            name: "協賛名",
            plan: .gold,
            grantedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let result = AdvertiserSponsorship(festivalId: "festival-1", sponsorship: sponsorship)

        #expect(try JSONDecoder().decode(AdvertiserSponsorship.self, from: JSONEncoder().encode(result)) == result)
    }

    @Test("資格確認DTOは署名取引とOptional planを保持する")
    func entitlementDTOsRoundTrip() throws {
        let request = SponsorshipEntitlementRequest(signedTransactionInfos: ["signed-1", "signed-2"])
        let response = SponsorshipEntitlementResponse(editionId: "edition-2027", plan: nil)
        let responseData = try JSONEncoder().encode(response)
        let responseObject = try #require(JSONSerialization.jsonObject(with: responseData) as? [String: Any])

        #expect(
            try JSONDecoder().decode(SponsorshipEntitlementRequest.self, from: JSONEncoder().encode(request)) == request
        )
        #expect(responseObject["plan"] is NSNull)
        #expect(try JSONDecoder().decode(SponsorshipEntitlementResponse.self, from: responseData) == response)
    }

    @Test("復元照会DTOは未紐付けのnil項目をNullで表現する")
    func purchaseLookupDTOsRoundTripUnclaimedTransaction() throws {
        let request = PurchaseLookupRequest(signedTransactionInfo: "signed-transaction")
        let response = PurchaseLookupResponse(festivalId: nil, editionId: nil, name: nil, isClaimed: false)
        let responseData = try JSONEncoder().encode(response)
        let responseObject = try #require(JSONSerialization.jsonObject(with: responseData) as? [String: Any])

        #expect(try JSONDecoder().decode(PurchaseLookupRequest.self, from: JSONEncoder().encode(request)) == request)
        #expect(responseObject["festivalId"] is NSNull)
        #expect(responseObject["editionId"] is NSNull)
        #expect(responseObject["name"] is NSNull)
        #expect(try JSONDecoder().decode(PurchaseLookupResponse.self, from: responseData) == response)
    }
}
