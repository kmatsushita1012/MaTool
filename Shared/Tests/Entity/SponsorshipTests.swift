import Foundation
import Shared
import Testing

struct SponsorshipTests {
    @Test("SponsorshipPlan は3つの購入プランをCodableで保持する")
    func plansRoundTrip() throws {
        let plans: [SponsorshipPlan] = [.silver, .gold, .platinum]
        let data = try JSONEncoder().encode(plans)

        #expect(try JSONDecoder().decode([SponsorshipPlan].self, from: data) == plans)
    }

    @Test("Silver は広告主アカウントなしの確定済み協賛として表現できる")
    func silverAllowsNoAdvertiserAccount() throws {
        let sponsorship = Sponsorship(
            id: "sponsorship-1",
            editionId: "edition-2027",
            name: "匿名協賛者",
            plan: .silver,
            grantedAt: Date(timeIntervalSince1970: 1_700_000_000),
            sourceTransactionIds: ["transaction-1", "transaction-2"]
        )
        let data = try JSONEncoder().encode(sponsorship)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(object["ownerId"] is NSNull)
        #expect(object["revokedAt"] is NSNull)
        #expect(try JSONDecoder().decode(Sponsorship.self, from: data) == sponsorship)
    }

    @Test("Gold/Platinum は広告主・年度・取消状態・根拠取引を保持する")
    func ownerAndRevocationFieldsRoundTrip() throws {
        let sponsorship = Sponsorship(
            id: "sponsorship-2",
            editionId: "edition-2027",
            ownerId: "advertiser-sub-1",
            name: "店舗名",
            plan: .platinum,
            grantedAt: Date(timeIntervalSince1970: 1_700_000_000),
            revokedAt: Date(timeIntervalSince1970: 1_700_000_100),
            sourceTransactionIds: ["transaction-1"]
        )

        let data = try JSONEncoder().encode(sponsorship)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(object["ownerId"] as? String == "advertiser-sub-1")
        #expect(object["storeId"] == nil)
        #expect(try JSONDecoder().decode(Sponsorship.self, from: data) == sponsorship)
    }
}
