import Foundation
import Shared

enum SponsorshipPurchaseMode: String, Codable, Equatable, Sendable {
    case single
    case annual
}

struct SponsorshipProduct: Identifiable, Equatable, Sendable {
    let id: SponsorshipProductID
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
        storeProducts: [StoreKitSponsorshipProduct]
    ) throws -> SponsorshipProductCatalog {
        let productsByID = Dictionary(storeProducts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let definitions: [(SponsorshipProductID, SponsorshipPlan, SponsorshipPurchaseMode)] = [
            (.silverSingle, .silver, .single),
            (.silverAnnual, .silver, .annual),
            (.goldSingle, .gold, .single),
            (.goldAnnual, .gold, .annual),
            (.platinumSingle, .platinum, .single),
            (.platinumAnnual, .platinum, .annual)
        ]

        let products = try definitions.map { productID, plan, mode -> SponsorshipProduct in
            let storeProductID = productID.rawValue
            guard let storeProduct = productsByID[storeProductID] else {
                throw AppError.system(.unexpected("協賛商品 \(storeProductID) がApp Storeに見つかりません。"))
            }
            let expectedKind: StoreKitSponsorshipProduct.Kind = mode == .single
                ? .nonRenewingSubscription
                : .autoRenewableSubscription
            guard storeProduct.kind == expectedKind else {
                throw AppError.validation(.badRequest("協賛商品 \(storeProductID) の商品種別が設定と一致しません。"))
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
                id: productID,
                plan: plan,
                mode: mode,
                displayName: storeProduct.displayName,
                displayPrice: storeProduct.displayPrice
            )
        }
        let annualGroupIDs = products
            .filter { $0.mode == .annual }
            .compactMap { product in productsByID[product.id.rawValue]?.subscriptionGroupID }
        guard Set(annualGroupIDs).count == 3 else {
            throw AppError.validation(.badRequest("協賛プランごとに別の購読グループを設定してください。"))
        }
        return SponsorshipProductCatalog(products: products)
    }
}
