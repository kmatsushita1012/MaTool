import Shared
import Testing
@testable import iOSApp

struct SponsorshipProductTests {
    @Test("6商品をplanとmodeに対応付け、StoreKitの表示名と価格を使う")
    func mapsSixProducts() throws {
        let ids = ConstantValues.testValue.sponsorshipProductIDs
        let catalog = try SponsorshipProductCatalog.make(
            storeProducts: [
                product(ids[.silverSingle]!, .nonRenewingSubscription, displayPrice: "¥500"),
                product(ids[.silverAnnual]!, .autoRenewableSubscription, displayPrice: "¥1,000", groupID: "silver-group"),
                product(ids[.goldSingle]!, .nonRenewingSubscription, displayPrice: "¥2,000"),
                product(ids[.goldAnnual]!, .autoRenewableSubscription, displayPrice: "¥3,000", groupID: "gold-group"),
                product(ids[.platinumSingle]!, .nonRenewingSubscription, displayPrice: "¥5,000"),
                product(ids[.platinumAnnual]!, .autoRenewableSubscription, displayPrice: "¥6,000", groupID: "platinum-group")
            ],
            ids: ids
        )

        #expect(catalog.products.count == 6)
        #expect(catalog.product(plan: .silver, mode: .single)?.id == ids[.silverSingle]!)
        #expect(catalog.product(plan: .silver, mode: .single)?.displayPrice == "¥500")
        #expect(catalog.product(plan: .silver, mode: .annual)?.plan == .silver)
        #expect(catalog.product(plan: .silver, mode: .annual)?.id == ids[.silverAnnual]!)
        #expect(catalog.product(plan: .silver, mode: .annual)?.displayPrice == "¥1,000")
        #expect(catalog.product(plan: .gold, mode: .single)?.mode == .single)
        #expect(catalog.product(plan: .gold, mode: .single)?.id == ids[.goldSingle]!)
        #expect(catalog.product(plan: .gold, mode: .single)?.displayPrice == "¥2,000")
        #expect(catalog.product(plan: .gold, mode: .annual)?.plan == .gold)
        #expect(catalog.product(plan: .gold, mode: .annual)?.id == ids[.goldAnnual]!)
        #expect(catalog.product(plan: .gold, mode: .annual)?.mode == .annual)
        #expect(catalog.product(plan: .gold, mode: .annual)?.displayPrice == "¥3,000")
        #expect(catalog.product(plan: .platinum, mode: .single)?.plan == .platinum)
        #expect(catalog.product(plan: .platinum, mode: .single)?.id == ids[.platinumSingle]!)
        #expect(catalog.product(plan: .platinum, mode: .single)?.displayPrice == "¥5,000")
        #expect(catalog.product(plan: .platinum, mode: .annual)?.plan == .platinum)
        #expect(catalog.product(plan: .platinum, mode: .annual)?.id == ids[.platinumAnnual]!)
        #expect(catalog.product(plan: .platinum, mode: .annual)?.mode == .annual)
        #expect(catalog.product(plan: .platinum, mode: .annual)?.displayPrice == "¥6,000")
        #expect(catalog.product(plan: .platinum, mode: .annual)?.displayName == ids[.platinumAnnual]!)
    }

    @Test("商品が欠落している場合は部分カタログを返さない")
    func rejectsMissingProduct() {
        let ids = ConstantValues.testValue.sponsorshipProductIDs
        let products = [
            product(ids[.silverSingle]!, .nonRenewingSubscription),
            product(ids[.silverAnnual]!, .autoRenewableSubscription, groupID: "silver-group"),
            product(ids[.goldSingle]!, .nonRenewingSubscription),
            product(ids[.goldAnnual]!, .autoRenewableSubscription, groupID: "gold-group"),
            product(ids[.platinumSingle]!, .nonRenewingSubscription)
        ]

        #expect(throws: AppError.system(.unexpected("協賛商品 \(ids[.platinumAnnual]!) がApp Storeに見つかりません。"))) {
            try SponsorshipProductCatalog.make(storeProducts: products, ids: ids)
        }
    }

    @Test("年額と単年度の商品種別が設定と異なる場合はエラーにする")
    func rejectsWrongStoreKitProductKind() {
        let ids = ConstantValues.testValue.sponsorshipProductIDs
        let products = SponsorshipProductID.allCases.compactMap { ids[$0] }.map { product($0, .autoRenewableSubscription) }

        #expect(throws: AppError.validation(.badRequest("協賛商品 \(ids[.silverSingle]!) の商品種別が設定と一致しません。"))) {
            try SponsorshipProductCatalog.make(storeProducts: products, ids: ids)
        }
    }

    @Test("年額商品の購読期間が1年でない場合は拒否する")
    func rejectsNonAnnualSubscriptionPeriod() {
        let ids = ConstantValues.testValue.sponsorshipProductIDs
        let products = [
            product(ids[.silverSingle]!, .nonRenewingSubscription),
            product(ids[.silverAnnual]!, .autoRenewableSubscription, period: SubscriptionPeriod(value: 1, unit: .month), groupID: "silver-group"),
            product(ids[.goldSingle]!, .nonRenewingSubscription),
            product(ids[.goldAnnual]!, .autoRenewableSubscription, groupID: "gold-group"),
            product(ids[.platinumSingle]!, .nonRenewingSubscription),
            product(ids[.platinumAnnual]!, .autoRenewableSubscription, groupID: "platinum-group")
        ]

        #expect(throws: AppError.validation(.badRequest("年額協賛商品の購読期間は1年にしてください。"))) {
            try SponsorshipProductCatalog.make(storeProducts: products, ids: ids)
        }
    }

    @Test("年額商品はプランごとに別の購読グループを使う")
    func rejectsSharedSubscriptionGroup() {
        let ids = ConstantValues.testValue.sponsorshipProductIDs
        let products = [
            product(ids[.silverSingle]!, .nonRenewingSubscription),
            product(ids[.silverAnnual]!, .autoRenewableSubscription, groupID: "shared-group"),
            product(ids[.goldSingle]!, .nonRenewingSubscription),
            product(ids[.goldAnnual]!, .autoRenewableSubscription, groupID: "shared-group"),
            product(ids[.platinumSingle]!, .nonRenewingSubscription),
            product(ids[.platinumAnnual]!, .autoRenewableSubscription, groupID: "platinum-group")
        ]

        #expect(throws: AppError.validation(.badRequest("協賛プランごとに別の購読グループを設定してください。"))) {
            try SponsorshipProductCatalog.make(storeProducts: products, ids: ids)
        }
    }

    @Test("商品ID設定の欠落を拒否する")
    func rejectsMissingConfiguredID() {
        var ids = ConstantValues.testValue.sponsorshipProductIDs
        ids[.platinumAnnual] = nil

        #expect(throws: AppError.validation(.badRequest("協賛商品の Product ID が設定されていません。"))) {
            try SponsorshipProductCatalog.make(storeProducts: [], ids: ids)
        }
    }

    @Test("商品IDの重複を拒否する")
    func rejectsDuplicateIDs() {
        var ids = ConstantValues.testValue.sponsorshipProductIDs
        ids[.silverAnnual] = ids[.silverSingle]

        #expect(throws: AppError.validation(.badRequest("協賛商品の Product ID が重複しています。"))) {
            try SponsorshipProductCatalog.make(storeProducts: [], ids: ids)
        }
    }

    private func product(
        _ id: String,
        _ kind: StoreKitSponsorshipProduct.Kind,
        displayPrice: String = "¥500",
        period: SubscriptionPeriod? = SubscriptionPeriod(value: 1, unit: .year),
        groupID: String? = nil
    ) -> StoreKitSponsorshipProduct {
        StoreKitSponsorshipProduct(
            id: id,
            displayName: id,
            displayPrice: displayPrice,
            kind: kind,
            subscriptionPeriod: kind == .autoRenewableSubscription ? period : nil,
            subscriptionGroupID: kind == .autoRenewableSubscription ? groupID : nil
        )
    }
}
