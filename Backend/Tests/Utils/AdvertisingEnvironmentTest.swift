import Testing
@testable import Backend

struct AdvertisingEnvironmentTest {
    @Test("6つの商品IDをプランと購入種別へマップする")
    func defaultSponsorshipProductCatalog() {
        let environment = AdvertisingEnvironment(environment: [:])

        #expect(environment.sponsorshipProducts.count == 6)
        #expect(environment.sponsorshipProducts["sponsorship.silver"] == .init(plan: .silver, kind: .singleYear))
        #expect(environment.sponsorshipProducts["sponsorship.silver.yearly"] == .init(plan: .silver, kind: .annual))
        #expect(environment.sponsorshipProducts["sponsorship.gold"] == .init(plan: .gold, kind: .singleYear))
        #expect(environment.sponsorshipProducts["sponsorship.gold.yearly"] == .init(plan: .gold, kind: .annual))
        #expect(environment.sponsorshipProducts["sponsorship.platinum"] == .init(plan: .platinum, kind: .singleYear))
        #expect(environment.sponsorshipProducts["sponsorship.platinum.yearly"] == .init(plan: .platinum, kind: .annual))
    }

    @Test("環境設定で商品IDを上書きし、旧Credit設定も移行中は読める")
    func customSponsorshipProductsAndLegacyCatalog() {
        let environment = AdvertisingEnvironment(environment: [
            "SPONSORSHIP_PRODUCT_ID_GOLD_ANNUAL": "custom.gold.yearly",
            "STORE_CREDIT_PRODUCT_ID_500": "legacy-500"
        ])

        #expect(environment.sponsorshipProducts["custom.gold.yearly"] == .init(plan: .gold, kind: .annual))
        #expect(environment.sponsorshipProducts["sponsorship.gold.yearly"] == nil)
        #expect(environment.productCredits["legacy-500"] == 500)
    }

    @Test("空の商品設定で対象商品を無効化できる")
    func emptySponsorshipProductConfigurationDisablesDefault() {
        let environment = AdvertisingEnvironment(environment: [
            "SPONSORSHIP_PRODUCT_ID_SILVER_SINGLE": ""
        ])

        #expect(environment.sponsorshipProducts["sponsorship.silver"] == nil)
        #expect(environment.sponsorshipProducts.count == 5)
    }
}
