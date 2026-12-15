import Shared
import Testing
@testable import iOSApp

struct SponsorshipProductTests {
    @Test("6商品をplanとmodeに対応付け、StoreKitの表示名と価格を使う")
    func mapsSixProducts() throws {
        let catalog = try SponsorshipProductCatalog.make(
            storeProducts: [
                product(.silverSingle, .nonRenewingSubscription, displayPrice: "¥500"),
                product(.silverAnnual, .autoRenewableSubscription, displayPrice: "¥1,000", groupID: "silver-group"),
                product(.goldSingle, .nonRenewingSubscription, displayPrice: "¥2,000"),
                product(.goldAnnual, .autoRenewableSubscription, displayPrice: "¥3,000", groupID: "gold-group"),
                product(.platinumSingle, .nonRenewingSubscription, displayPrice: "¥5,000"),
                product(.platinumAnnual, .autoRenewableSubscription, displayPrice: "¥6,000", groupID: "platinum-group"),
            ]
        )

        #expect(catalog.products.count == 6)
        #expect(catalog.product(plan: .silver, mode: .single)?.id == .silverSingle)
        #expect(catalog.product(plan: .silver, mode: .single)?.displayPrice == "¥500")
        #expect(catalog.product(plan: .silver, mode: .annual)?.plan == .silver)
        #expect(catalog.product(plan: .silver, mode: .annual)?.id == .silverAnnual)
        #expect(catalog.product(plan: .silver, mode: .annual)?.displayPrice == "¥1,000")
        #expect(catalog.product(plan: .gold, mode: .single)?.mode == .single)
        #expect(catalog.product(plan: .gold, mode: .single)?.id == .goldSingle)
        #expect(catalog.product(plan: .gold, mode: .single)?.displayPrice == "¥2,000")
        #expect(catalog.product(plan: .gold, mode: .annual)?.plan == .gold)
        #expect(catalog.product(plan: .gold, mode: .annual)?.id == .goldAnnual)
        #expect(catalog.product(plan: .gold, mode: .annual)?.mode == .annual)
        #expect(catalog.product(plan: .gold, mode: .annual)?.displayPrice == "¥3,000")
        #expect(catalog.product(plan: .platinum, mode: .single)?.plan == .platinum)
        #expect(catalog.product(plan: .platinum, mode: .single)?.id == .platinumSingle)
        #expect(catalog.product(plan: .platinum, mode: .single)?.displayPrice == "¥5,000")
        #expect(catalog.product(plan: .platinum, mode: .annual)?.plan == .platinum)
        #expect(catalog.product(plan: .platinum, mode: .annual)?.id == .platinumAnnual)
        #expect(catalog.product(plan: .platinum, mode: .annual)?.mode == .annual)
        #expect(catalog.product(plan: .platinum, mode: .annual)?.displayPrice == "¥6,000")
        #expect(
            catalog.product(plan: .platinum, mode: .annual)?.displayName == SponsorshipProductID.platinumAnnual.rawValue
        )
    }

    @Test("商品が欠落している場合は部分カタログを返さない")
    func rejectsMissingProduct() {
        let products = [
            product(.silverSingle, .nonRenewingSubscription),
            product(.silverAnnual, .autoRenewableSubscription, groupID: "silver-group"),
            product(.goldSingle, .nonRenewingSubscription),
            product(.goldAnnual, .autoRenewableSubscription, groupID: "gold-group"),
            product(.platinumSingle, .nonRenewingSubscription),
        ]

        #expect(
            throws: AppError.system(
                .unexpected("協賛商品 \(SponsorshipProductID.platinumAnnual.rawValue) がApp Storeに見つかりません。"))
        ) {
            try SponsorshipProductCatalog.make(storeProducts: products)
        }
    }

    @Test("年額と単年度の商品種別が設定と異なる場合はエラーにする")
    func rejectsWrongStoreKitProductKind() {
        let products = SponsorshipProductID.allCases.map { product($0, .autoRenewableSubscription) }

        #expect(
            throws: AppError.validation(
                .badRequest("協賛商品 \(SponsorshipProductID.silverSingle.rawValue) の商品種別が設定と一致しません。"))
        ) {
            try SponsorshipProductCatalog.make(storeProducts: products)
        }
    }

    @Test("年額商品の購読期間が1年でない場合は拒否する")
    func rejectsNonAnnualSubscriptionPeriod() {
        let products = [
            product(.silverSingle, .nonRenewingSubscription),
            product(
                .silverAnnual, .autoRenewableSubscription, period: SubscriptionPeriod(value: 1, unit: .month),
                groupID: "silver-group"),
            product(.goldSingle, .nonRenewingSubscription),
            product(.goldAnnual, .autoRenewableSubscription, groupID: "gold-group"),
            product(.platinumSingle, .nonRenewingSubscription),
            product(.platinumAnnual, .autoRenewableSubscription, groupID: "platinum-group"),
        ]

        #expect(throws: AppError.validation(.badRequest("年額協賛商品の購読期間は1年にしてください。"))) {
            try SponsorshipProductCatalog.make(storeProducts: products)
        }
    }

    @Test("年額商品はプランごとに別の購読グループを使う")
    func rejectsSharedSubscriptionGroup() {
        let products = [
            product(.silverSingle, .nonRenewingSubscription),
            product(.silverAnnual, .autoRenewableSubscription, groupID: "shared-group"),
            product(.goldSingle, .nonRenewingSubscription),
            product(.goldAnnual, .autoRenewableSubscription, groupID: "shared-group"),
            product(.platinumSingle, .nonRenewingSubscription),
            product(.platinumAnnual, .autoRenewableSubscription, groupID: "platinum-group"),
        ]

        #expect(throws: AppError.validation(.badRequest("協賛プランごとに別の購読グループを設定してください。"))) {
            try SponsorshipProductCatalog.make(storeProducts: products)
        }
    }

    private func product(
        _ productID: SponsorshipProductID,
        _ kind: StoreKitSponsorshipProduct.Kind,
        displayPrice: String = "¥500",
        period: SubscriptionPeriod? = SubscriptionPeriod(value: 1, unit: .year),
        groupID: String? = nil
    ) -> StoreKitSponsorshipProduct {
        StoreKitSponsorshipProduct(
            id: productID.rawValue,
            displayName: productID.rawValue,
            displayPrice: displayPrice,
            kind: kind,
            subscriptionPeriod: kind == .autoRenewableSubscription ? period : nil,
            subscriptionGroupID: kind == .autoRenewableSubscription ? groupID : nil
        )
    }
}
