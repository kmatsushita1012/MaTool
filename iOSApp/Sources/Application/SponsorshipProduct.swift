import Foundation
import Shared

enum SponsorshipPurchaseMode: String, Codable, Equatable, Sendable {
    case single
    case annual
}

struct SponsorshipProduct: Identifiable, Equatable, Sendable {
    let id: String
    let plan: SponsorshipPlan
    let mode: SponsorshipPurchaseMode
    let displayName: String
    let displayPrice: String
}

struct SponsorshipProductCatalog: Equatable, Sendable {
    var products: [SponsorshipProduct] = []
    var errorMessage: String?
    var isLoading = false
    var hasAttemptedLoad = false

    func product(plan: SponsorshipPlan, mode: SponsorshipPurchaseMode) -> SponsorshipProduct? {
        products.first { $0.plan == plan && $0.mode == mode }
    }

    static func make(
        storeProducts: [StoreKitSponsorshipProduct],
        ids: SponsorshipProductIDs
    ) throws -> SponsorshipProductCatalog {
        guard Set(ids.all).count == 6 else {
            throw AppError.validation(.badRequest("協賛商品の Product ID が重複しています。"))
        }

        let productsByID = Dictionary(storeProducts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let definitions: [(String, SponsorshipPlan, SponsorshipPurchaseMode)] = [
            (ids.silverSingle, .silver, .single),
            (ids.silverAnnual, .silver, .annual),
            (ids.goldSingle, .gold, .single),
            (ids.goldAnnual, .gold, .annual),
            (ids.platinumSingle, .platinum, .single),
            (ids.platinumAnnual, .platinum, .annual)
        ]

        let products = try definitions.map { id, plan, mode -> SponsorshipProduct in
            guard let storeProduct = productsByID[id] else {
                throw AppError.system(.unexpected("協賛商品 \(id) がApp Storeに見つかりません。"))
            }
            let expectedKind: StoreKitSponsorshipProduct.Kind = mode == .single
                ? .nonRenewingSubscription
                : .autoRenewableSubscription
            guard storeProduct.kind == expectedKind else {
                throw AppError.validation(.badRequest("協賛商品 \(id) の商品種別が設定と一致しません。"))
            }
            if mode == .annual {
                guard storeProduct.subscriptionPeriod == SubscriptionPeriod(value: 1, unit: .year) else {
                    throw AppError.validation(.badRequest("年額協賛商品の購読期間は1年にしてください。"))
                }
                guard let groupID = storeProduct.subscriptionGroupID, !groupID.isEmpty else {
                    throw AppError.validation(.badRequest("年額協賛商品に購読グループが設定されていません。"))
                }
            }
            return SponsorshipProduct(
                id: id,
                plan: plan,
                mode: mode,
                displayName: storeProduct.displayName,
                displayPrice: storeProduct.displayPrice
            )
        }
        let annualGroupIDs = products
            .filter { $0.mode == .annual }
            .compactMap { product in productsByID[product.id]?.subscriptionGroupID }
        guard Set(annualGroupIDs).count == 3 else {
            throw AppError.validation(.badRequest("協賛プランごとに別の購読グループを設定してください。"))
        }
        return SponsorshipProductCatalog(products: products)
    }
}
