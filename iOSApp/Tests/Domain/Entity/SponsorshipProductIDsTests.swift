import Testing
@testable import iOSApp

struct SponsorshipProductIDsTests {
    @Test("商品IDを仕様順で6件保持する")
    func allReturnsSixConfiguredIDsInOrder() {
        let ids = SponsorshipProductIDs(
            silverSingle: "s1", silverAnnual: "s2",
            goldSingle: "g1", goldAnnual: "g2",
            platinumSingle: "p1", platinumAnnual: "p2"
        )

        #expect(ids.all == ["s1", "s2", "g1", "g2", "p1", "p2"])
    }
}
