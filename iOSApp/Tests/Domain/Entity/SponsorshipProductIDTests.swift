import Testing
@testable import iOSApp

struct SponsorshipProductIDTests {
    @Test("商品ID enumは仕様順に6商品を定義する")
    func allCasesContainSixConfiguredIDsInOrder() {
        #expect(
            SponsorshipProductID.allCases.map(\.rawValue) == [
                "sponsorship.silver.single", "sponsorship.silver.annual",
                "sponsorship.gold.single", "sponsorship.gold.annual",
                "sponsorship.platinum.single", "sponsorship.platinum.annual",
            ])
    }
}
