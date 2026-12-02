//
//  ConstantValues.swift
//  MaTool
//
//  Created by 松下和也 on 2025/11/12.
//
import Dependencies
import Foundation

extension DependencyValues {
  var values: ConstantValues {
    get { self[ConstantValues.self] }
    set { self[ConstantValues.self] = newValue }
  }
}

struct ConstantValues:Sendable {
    let apiBaseUrl: String
    let appStatusUrl: String
    let defaultFestivalKey: String
    let defaultDistrictKey: String
    let loginIdKey: String
    let hasLaunchedBeforeKey: String
    let userGuideUrl: String
    let contactURL: String
    let isLiquidGlassEnabled: Bool
    let admobAppId: String?
    let publicMapInterstitialAdUnitId: String?
    let publicMapBannerAdUnitId: String?
    let storeCreditProductId500: String?
    let storeCreditProductId1000: String?
    let sponsorshipProductIdSilverSingle: String
    let sponsorshipProductIdSilverAnnual: String
    let sponsorshipProductIdGoldSingle: String
    let sponsorshipProductIdGoldAnnual: String
    let sponsorshipProductIdPlatinumSingle: String
    let sponsorshipProductIdPlatinumAnnual: String

    init(
        apiBaseUrl: String,
        appStatusUrl: String,
        defaultFestivalKey: String,
        defaultDistrictKey: String,
        loginIdKey: String,
        hasLaunchedBeforeKey: String,
        userGuideUrl: String,
        contactURL: String,
        isLiquidGlassEnabled: Bool,
        admobAppId: String?,
        publicMapInterstitialAdUnitId: String?,
        publicMapBannerAdUnitId: String?,
        storeCreditProductId500: String?,
        storeCreditProductId1000: String?,
        sponsorshipProductIdSilverSingle: String = "sponsorship.silver.single",
        sponsorshipProductIdSilverAnnual: String = "sponsorship.silver.annual",
        sponsorshipProductIdGoldSingle: String = "sponsorship.gold.single",
        sponsorshipProductIdGoldAnnual: String = "sponsorship.gold.annual",
        sponsorshipProductIdPlatinumSingle: String = "sponsorship.platinum.single",
        sponsorshipProductIdPlatinumAnnual: String = "sponsorship.platinum.annual"
    ) {
        self.apiBaseUrl = apiBaseUrl
        self.appStatusUrl = appStatusUrl
        self.defaultFestivalKey = defaultFestivalKey
        self.defaultDistrictKey = defaultDistrictKey
        self.loginIdKey = loginIdKey
        self.hasLaunchedBeforeKey = hasLaunchedBeforeKey
        self.userGuideUrl = userGuideUrl
        self.contactURL = contactURL
        self.isLiquidGlassEnabled = isLiquidGlassEnabled
        self.admobAppId = admobAppId
        self.publicMapInterstitialAdUnitId = publicMapInterstitialAdUnitId
        self.publicMapBannerAdUnitId = publicMapBannerAdUnitId
        self.storeCreditProductId500 = storeCreditProductId500
        self.storeCreditProductId1000 = storeCreditProductId1000
        self.sponsorshipProductIdSilverSingle = sponsorshipProductIdSilverSingle
        self.sponsorshipProductIdSilverAnnual = sponsorshipProductIdSilverAnnual
        self.sponsorshipProductIdGoldSingle = sponsorshipProductIdGoldSingle
        self.sponsorshipProductIdGoldAnnual = sponsorshipProductIdGoldAnnual
        self.sponsorshipProductIdPlatinumSingle = sponsorshipProductIdPlatinumSingle
        self.sponsorshipProductIdPlatinumAnnual = sponsorshipProductIdPlatinumAnnual
    }

    var sponsorshipProductIDs: SponsorshipProductIDs {
        SponsorshipProductIDs(
            silverSingle: sponsorshipProductIdSilverSingle,
            silverAnnual: sponsorshipProductIdSilverAnnual,
            goldSingle: sponsorshipProductIdGoldSingle,
            goldAnnual: sponsorshipProductIdGoldAnnual,
            platinumSingle: sponsorshipProductIdPlatinumSingle,
            platinumAnnual: sponsorshipProductIdPlatinumAnnual
        )
    }

    static let standardSponsorshipProductIDs = SponsorshipProductIDs(
        silverSingle: "sponsorship.silver.single",
        silverAnnual: "sponsorship.silver.annual",
        goldSingle: "sponsorship.gold.single",
        goldAnnual: "sponsorship.gold.annual",
        platinumSingle: "sponsorship.platinum.single",
        platinumAnnual: "sponsorship.platinum.annual"
    )
}

extension ConstantValues: DependencyKey {
    private static let apiBaseUrlKey = "MATOOL_API_BASE_URL"
    private static let userGuideUrlKey = "MATOOL_USER_GUIDE_URL"
    private static let contactUrlKey = "MATOOL_CONTACT_URL"
    private static let admobAppIdKey = "MATOOL_ADMOB_APP_ID"
    private static let publicMapInterstitialAdUnitIdKey = "MATOOL_PUBLIC_MAP_INTERSTITIAL_AD_UNIT_ID"
    private static let publicMapBannerAdUnitIdKey = "MATOOL_PUBLIC_MAP_BANNER_AD_UNIT_ID"
    private static let storeCreditProductId500Key = "MATOOL_STORE_CREDIT_PRODUCT_ID_500"
    private static let storeCreditProductId1000Key = "MATOOL_STORE_CREDIT_PRODUCT_ID_1000"

    static let testValue = Self(
        apiBaseUrl: "",
        appStatusUrl: "",
        defaultFestivalKey: "region",
        defaultDistrictKey: "district",
        loginIdKey: "login",
        hasLaunchedBeforeKey: "hasLaunchedBefore",
        userGuideUrl: "",
        contactURL: "",
        isLiquidGlassEnabled: false,
        admobAppId: nil,
        publicMapInterstitialAdUnitId: nil,
        publicMapBannerAdUnitId: nil,
        storeCreditProductId500: "credit-500",
        storeCreditProductId1000: "credit-1000"
    )

    private static func value(fromXCConfig key: String) -> String {
        let configName: String = {
            #if DEBUG
                "Debug"
            #else
                "Release"
            #endif
        }()

        guard let url = Bundle.main.url(forResource: configName, withExtension: "xcconfig") else {
            fatalError("\(configName).xcconfig がアプリに含まれていません")
        }

        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            fatalError("\(configName).xcconfig の読み込みに失敗しました")
        }

        let prefix = "\(key) ="
        let lines = content.components(separatedBy: .newlines)

        guard
            let line = lines.first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix(prefix) }),
            let value = line.split(separator: "=", maxSplits: 1).last?.trimmingCharacters(in: .whitespacesAndNewlines),
            !value.isEmpty
        else {
            fatalError("\(configName).xcconfig に \(key) が設定されていません")
        }

        return value
    }

    private static func optionalValue(fromXCConfig key: String) -> String? {
        let configName: String = {
            #if DEBUG
                "Debug"
            #else
                "Release"
            #endif
        }()

        guard let url = Bundle.main.url(forResource: configName, withExtension: "xcconfig"),
              let content = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }

        let prefix = "\(key) ="
        let lines = content.components(separatedBy: .newlines)
        guard
            let line = lines.first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix(prefix) }),
            let rawValue = line.split(separator: "=", maxSplits: 1).last?.trimmingCharacters(in: .whitespacesAndNewlines),
            !rawValue.isEmpty
        else {
            return nil
        }

        return rawValue
    }

    static let liveValue = Self(
        apiBaseUrl: value(fromXCConfig: apiBaseUrlKey),
        appStatusUrl: "https://studiomk-app-assets.s3.ap-northeast-1.amazonaws.com/MaTool/app-config.json",
        defaultFestivalKey: "region",
        defaultDistrictKey: "district",
        loginIdKey: "login",
        hasLaunchedBeforeKey: "hasLaunchedBefore",
        userGuideUrl: value(fromXCConfig: userGuideUrlKey),
        contactURL: value(fromXCConfig: contactUrlKey),
        isLiquidGlassEnabled: {
            let uiDesignRequiresCompatibility = Bundle.main.object(forInfoDictionaryKey: "UIDesignRequiresCompatibility") as? Bool ?? false
            if #available(iOS 26.0, *), !uiDesignRequiresCompatibility {
                return true
            } else {
                return false
            }
        }(),
        admobAppId: optionalValue(fromXCConfig: admobAppIdKey),
        publicMapInterstitialAdUnitId: optionalValue(fromXCConfig: publicMapInterstitialAdUnitIdKey),
        publicMapBannerAdUnitId: optionalValue(fromXCConfig: publicMapBannerAdUnitIdKey),
        storeCreditProductId500: optionalValue(fromXCConfig: storeCreditProductId500Key),
        storeCreditProductId1000: optionalValue(fromXCConfig: storeCreditProductId1000Key),
        sponsorshipProductIdSilverSingle: optionalValue(fromXCConfig: "MATOOL_SPONSORSHIP_PRODUCT_ID_SILVER_SINGLE") ?? "sponsorship.silver.single",
        sponsorshipProductIdSilverAnnual: optionalValue(fromXCConfig: "MATOOL_SPONSORSHIP_PRODUCT_ID_SILVER_ANNUAL") ?? "sponsorship.silver.annual",
        sponsorshipProductIdGoldSingle: optionalValue(fromXCConfig: "MATOOL_SPONSORSHIP_PRODUCT_ID_GOLD_SINGLE") ?? "sponsorship.gold.single",
        sponsorshipProductIdGoldAnnual: optionalValue(fromXCConfig: "MATOOL_SPONSORSHIP_PRODUCT_ID_GOLD_ANNUAL") ?? "sponsorship.gold.annual",
        sponsorshipProductIdPlatinumSingle: optionalValue(fromXCConfig: "MATOOL_SPONSORSHIP_PRODUCT_ID_PLATINUM_SINGLE") ?? "sponsorship.platinum.single",
        sponsorshipProductIdPlatinumAnnual: optionalValue(fromXCConfig: "MATOOL_SPONSORSHIP_PRODUCT_ID_PLATINUM_ANNUAL") ?? "sponsorship.platinum.annual"
    )
}
