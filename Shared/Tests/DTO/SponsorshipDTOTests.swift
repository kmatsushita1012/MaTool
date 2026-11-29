import Foundation
import Shared
import Testing

struct SponsorshipDTOTests {
    @Test("公開協賛DTOは決済・個人情報を含めずFestival/Edition単位で返す")
    func publicCreditsDoNotExposePrivateFields() throws {
        let sponsorship = Sponsorship(
            id: "sponsorship-1",
            editionId: "edition-2027",
            storeId: "store-1",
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
        let credit = try #require((object["credits"] as? [[String: Any]])?.first)

        #expect(object["festivalId"] as? String == "festival-1")
        #expect(object["editionId"] as? String == "edition-2027")
        #expect(credit["id"] as? String == "sponsorship-1")
        #expect(credit["storeId"] as? String == "store-1")
        #expect(credit["sourceTransactionIds"] == nil)
        #expect(credit["grantedAt"] == nil)
        #expect(credit["originalTransactionId"] == nil)
        #expect(try JSONDecoder().decode(SponsorshipCreditsResponse.self, from: data) == response)
    }

    @Test("PurchaseClaimRequest はSilverの祭典と掲載名を任意で送れる")
    func purchaseClaimRequestRoundTripsOptionalSilverFields() throws {
        let request = PurchaseClaimRequest(
            signedTransactionInfo: "signed-transaction",
            festivalId: "festival-1",
            name: "掲載名"
        )
        let data = try JSONEncoder().encode(request)

        #expect(try JSONDecoder().decode(PurchaseClaimRequest.self, from: data) == request)
        #expect(PurchaseClaimRequest(signedTransactionInfo: "signed-transaction").festivalId == nil)
    }

    @Test("PurchaseResult は確定済みSponsorshipを返せる")
    func purchaseResultContainsSponsorship() throws {
        let sponsorship = Sponsorship(
            id: "sponsorship-1",
            editionId: "edition-2027",
            name: "掲載名",
            plan: .silver,
            grantedAt: Date(timeIntervalSince1970: 1_700_000_000),
            sourceTransactionIds: ["transaction-1"]
        )
        let result = PurchaseResult(transactionId: "transaction-1", sponsorship: sponsorship)

        #expect(try JSONDecoder().decode(PurchaseResult.self, from: JSONEncoder().encode(result)) == result)
        #expect(result.sponsorship == sponsorship)
    }
}
