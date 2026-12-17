import AppStoreServerLibrary
import Dependencies
import Foundation
import Shared

enum AdvertisingEnvironmentKey: DependencyKey {
    static let liveValue = AdvertisingEnvironment()
}

extension DependencyValues {
    var advertisingEnvironment: AdvertisingEnvironment {
        get { self[AdvertisingEnvironmentKey.self] }
        set { self[AdvertisingEnvironmentKey.self] = newValue }
    }
}

struct AdvertisingEnvironment: Sendable {
    enum PurchaseKind: Sendable, Equatable { case singleYear, annual }
    struct SponsorshipProduct: Sendable, Equatable {
        let plan: SponsorshipPlan
        let kind: PurchaseKind
    }
    let maximumStoresPerOwner: Int
    let impressionTokenSecret: String
    let appStoreBundleId: String
    let appStoreAppId: Int64?
    let appStoreAPIKeyId: String
    let appStoreAPIIssuerId: String
    let appStoreAPIPrivateKeyBase64: String
    let appStoreEnvironment: AppStoreEnvironment
    let appleRootCertificates: [Data]
    let productCredits: [String: Int]
    let sponsorshipProducts: [String: SponsorshipProduct]
    let reportTopicARN: String

    init(environment supplied: [String: String]? = nil) {
        let environment = supplied ?? Environment.resolvedVariables()
        maximumStoresPerOwner = max(1, Int(environment["ADVERTISEMENT_MAX_STORES_PER_OWNER"] ?? "10") ?? 10)
        impressionTokenSecret = environment["ADVERTISEMENT_IMPRESSION_TOKEN_SECRET"] ?? ""
        appStoreBundleId = environment["APP_STORE_BUNDLE_ID"] ?? ""
        appStoreAppId = environment["APP_STORE_APP_ID"].flatMap(Int64.init)
        appStoreAPIKeyId = environment["APP_STORE_API_KEY_ID"] ?? ""
        appStoreAPIIssuerId = environment["APP_STORE_API_ISSUER_ID"] ?? ""
        appStoreAPIPrivateKeyBase64 = environment["APP_STORE_API_PRIVATE_KEY_BASE64"] ?? ""
        appStoreEnvironment =
            environment["APP_STORE_ENVIRONMENT"]?.lowercased() == "production" ? .production : .sandbox
        appleRootCertificates = (environment["APPLE_ROOT_CA_CERTIFICATES_BASE64"] ?? "")
            .split(separator: ",")
            .compactMap { Data(base64Encoded: String($0).trimmingCharacters(in: .whitespacesAndNewlines)) }
        var credits: [String: Int] = [:]
        if let product = environment["STORE_CREDIT_PRODUCT_ID_500"], !product.isEmpty { credits[product] = 500 }
        if let product = environment["STORE_CREDIT_PRODUCT_ID_1000"], !product.isEmpty { credits[product] = 1_000 }
        productCredits = credits
        var sponsorshipProducts: [String: SponsorshipProduct] = [:]
        for plan in [SponsorshipPlan.silver, .gold, .platinum] {
            for kind in [PurchaseKind.singleYear, .annual] {
                let suffix = kind == .singleYear ? "SINGLE" : "ANNUAL"
                let key = "SPONSORSHIP_PRODUCT_ID_\(plan.rawValue.uppercased())_\(suffix)"
                let defaultSuffix = kind == .singleYear ? "single" : "annual"
                let defaultProduct = "sponsorship.\(plan.rawValue).\(defaultSuffix)"
                if let configuredProduct = environment[key] {
                    if !configuredProduct.isEmpty {
                        sponsorshipProducts[configuredProduct] = SponsorshipProduct(plan: plan, kind: kind)
                    }
                } else {
                    sponsorshipProducts[defaultProduct] = SponsorshipProduct(plan: plan, kind: kind)
                }
            }
        }
        self.sponsorshipProducts = sponsorshipProducts
        reportTopicARN = environment["ADVERTISEMENT_REPORT_TOPIC_ARN"] ?? ""
    }
}
