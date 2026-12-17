import Dependencies
import Testing
@testable import iOSApp

struct ConstantValuesTests {
    @Test("DependencyValuesの値を差し替えると全ての設定値を一貫して読み出せる")
    func injectedValuesAreReadThroughDependencyKey() {
        let actual = withDependencies {
            $0.values = .testFixture
        } operation: {
            @Dependency(\.values) var values
            return values
        }

        #expect(actual.apiBaseUrl.isEmpty)
        #expect(actual.appStatusUrl.isEmpty)
        #expect(actual.defaultFestivalKey == "region")
        #expect(actual.defaultDistrictKey == "district")
        #expect(actual.loginIdKey == "login")
        #expect(actual.hasLaunchedBeforeKey == "hasLaunchedBefore")
        #expect(actual.userGuideUrl.isEmpty)
        #expect(actual.contactURL.isEmpty)
        #expect(actual.isLiquidGlassEnabled == false)
        #expect(actual.admobAppId == nil)
        #expect(actual.publicMapInterstitialAdUnitId == nil)
        #expect(actual.publicMapBannerAdUnitId == nil)
        #expect(
            SponsorshipProductID.allCases.map(\.rawValue) == [
                "sponsorship.silver.single", "sponsorship.silver.annual",
                "sponsorship.gold.single", "sponsorship.gold.annual",
                "sponsorship.platinum.single", "sponsorship.platinum.annual"
            ])
        #expect(Set(SponsorshipProductID.allCases.map(\.rawValue)).count == 6)
    }

    @Test("独立した依存スコープでは設定URLと広告IDが混同されない")
    func separateScopesKeepDistinctSettings() {
        let first = withDependencies {
            $0.values = .testFixture
        } operation: {
            @Dependency(\.values) var values
            return values.apiBaseUrl
        }
        let configured = ConstantValues(
            apiBaseUrl: "https://api.example.com",
            appStatusUrl: "https://status.example.com",
            defaultFestivalKey: "festival",
            defaultDistrictKey: "district",
            loginIdKey: "login",
            hasLaunchedBeforeKey: "launch",
            userGuideUrl: "https://guide.example.com",
            contactURL: "https://contact.example.com",
            isLiquidGlassEnabled: true,
            admobAppId: "app-id",
            publicMapInterstitialAdUnitId: "interstitial-id",
            publicMapBannerAdUnitId: "banner-id",
            storeCreditProductId500: "credit-500",
            storeCreditProductId1000: "credit-1000"
        )
        let second = withDependencies {
            $0.values = configured
        } operation: {
            @Dependency(\.values) var values
            return values
        }

        #expect(first.isEmpty)
        #expect(second.apiBaseUrl == "https://api.example.com")
        #expect(second.appStatusUrl == "https://status.example.com")
        #expect(second.isLiquidGlassEnabled)
        #expect(second.admobAppId == "app-id")
        #expect(second.publicMapInterstitialAdUnitId == "interstitial-id")
        #expect(second.publicMapBannerAdUnitId == "banner-id")
        #expect(second.storeCreditProductId500 == "credit-500")
        #expect(second.storeCreditProductId1000 == "credit-1000")
    }

    #if DEBUG
        @Test("空のxcconfig値は未設定として扱う")
        func emptyXCConfigValuesAreAbsent() {
            let content = [
                "FESTIVAL_ADMIN_ID =",
                "FESTIVAL_ADMIN_PASSWORD =   ",
                "DISTRICT_ADMIN_ID = district-id"
            ].joined(separator: "\n")

            #expect(optionalXCConfigValue(in: content, for: "FESTIVAL_ADMIN_ID") == nil)
            #expect(optionalXCConfigValue(in: content, for: "FESTIVAL_ADMIN_PASSWORD") == nil)
            #expect(optionalXCConfigValue(in: content, for: "DISTRICT_ADMIN_ID") == "district-id")
            #expect(optionalXCConfigValue(in: content, for: "ADVERTISER_ID") == nil)
        }

        @Test("デバッグログインはIDとパスワードがそろった権限だけを表示する")
        func debugLoginRolesRequireCompleteCredentials() {
            let credentials = DebugLoginCredentials(
                festivalAdminID: "festival-id",
                festivalAdminPassword: "festival-password",
                districtAdminID: "district-id",
                districtAdminPassword: "",
                advertiserID: nil,
                advertiserPassword: "advertiser-password"
            )

            #expect(credentials.availableRoles == [.headquarter])
            #expect(credentials.account(for: .district) == nil)
            #expect(credentials.account(for: .advertiser) == nil)
        }

        @Test("各デバッグログイン権限は対応する認証情報を返す")
        func debugLoginRolesReturnMatchingCredentials() {
            let credentials = DebugLoginCredentials(
                festivalAdminID: "festival-id",
                festivalAdminPassword: "festival-password",
                districtAdminID: "district-id",
                districtAdminPassword: "district-password",
                advertiserID: "advertiser@example.com",
                advertiserPassword: "advertiser-password"
            )

            #expect(credentials.availableRoles == [.headquarter, .district, .advertiser])
            #expect(credentials.account(for: .headquarter) == .init(id: "festival-id", password: "festival-password"))
            #expect(credentials.account(for: .district) == .init(id: "district-id", password: "district-password"))
            #expect(
                credentials.account(for: .advertiser)
                    == .init(id: "advertiser@example.com", password: "advertiser-password")
            )
            #expect(DebugLoginCredentials.empty.availableRoles.isEmpty)
        }
    #endif
}
