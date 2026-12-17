//
//  ConstantValues.swift
//  MaTool
//
//  Created by 松下和也 on 2025/11/12.
//
import Dependencies
import Foundation

func optionalXCConfigValue(in content: String, for key: String) -> String? {
    let prefix = "\(key) ="
    guard
        let line = content.components(separatedBy: .newlines).first(where: {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix(prefix)
        }),
        let separator = line.firstIndex(of: "=")
    else {
        return nil
    }

    let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
    return value.isEmpty ? nil : value
}

#if DEBUG
    struct DebugLoginCredentials: Equatable, Sendable {
        enum Role: CaseIterable, Equatable, Identifiable, Sendable {
            case headquarter
            case district
            case advertiser

            var id: Self { self }
        }

        struct Account: Equatable, Sendable {
            let id: String
            let password: String
        }

        let headquarter: Account?
        let district: Account?
        let advertiser: Account?

        init(
            festivalAdminID: String? = nil,
            festivalAdminPassword: String? = nil,
            districtAdminID: String? = nil,
            districtAdminPassword: String? = nil,
            advertiserID: String? = nil,
            advertiserPassword: String? = nil
        ) {
            headquarter = Self.account(id: festivalAdminID, password: festivalAdminPassword)
            district = Self.account(id: districtAdminID, password: districtAdminPassword)
            advertiser = Self.account(id: advertiserID, password: advertiserPassword)
        }

        var availableRoles: [Role] {
            Role.allCases.filter { account(for: $0) != nil }
        }

        func account(for role: Role) -> Account? {
            switch role {
            case .headquarter: headquarter
            case .district: district
            case .advertiser: advertiser
            }
        }

        static let empty = Self()

        private static func account(id: String?, password: String?) -> Account? {
            guard let id, !id.isEmpty, let password, !password.isEmpty else { return nil }
            return Account(id: id, password: password)
        }
    }

    extension DependencyValues {
        var debugLoginCredentials: DebugLoginCredentials {
            get { self[DebugLoginCredentials.self] }
            set { self[DebugLoginCredentials.self] = newValue }
        }
    }

    extension DebugLoginCredentials: DependencyKey {
        static let liveValue = ConstantValues.debugLoginCredentials
        static let testValue = DebugLoginCredentials.empty
    }
#endif

extension DependencyValues {
    var values: ConstantValues {
        get { self[ConstantValues.self] }
        set { self[ConstantValues.self] = newValue }
    }
}

struct ConstantValues: Sendable {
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
        storeCreditProductId1000: String?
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
    }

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
    #if DEBUG
        private static let festivalAdminIDKey = "FESTIVAL_ADMIN_ID"
        private static let festivalAdminPasswordKey = "FESTIVAL_ADMIN_PASSWORD"
        private static let districtAdminIDKey = "DISTRICT_ADMIN_ID"
        private static let districtAdminPasswordKey = "DISTRICT_ADMIN_PASSWORD"
        private static let advertiserIDKey = "ADVERTISER_ID"
        private static let advertiserPasswordKey = "ADVERTISER_PASSWORD"
    #endif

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
            let content = try? String(contentsOf: url, encoding: .utf8)
        else {
            return nil
        }

        return optionalXCConfigValue(in: content, for: key)
    }

    #if DEBUG
        static let debugLoginCredentials = DebugLoginCredentials(
            festivalAdminID: optionalValue(fromXCConfig: festivalAdminIDKey),
            festivalAdminPassword: optionalValue(fromXCConfig: festivalAdminPasswordKey),
            districtAdminID: optionalValue(fromXCConfig: districtAdminIDKey),
            districtAdminPassword: optionalValue(fromXCConfig: districtAdminPasswordKey),
            advertiserID: optionalValue(fromXCConfig: advertiserIDKey),
            advertiserPassword: optionalValue(fromXCConfig: advertiserPasswordKey)
        )
    #endif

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
            let uiDesignRequiresCompatibility =
                Bundle.main.object(forInfoDictionaryKey: "UIDesignRequiresCompatibility") as? Bool ?? false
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
    )
}
