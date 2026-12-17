import Foundation
import Testing
@testable import iOSApp

struct UserDefaultsManagerTests {
    @Test("購入draftを保存し別インスタンスから復元できる")
    func persistsPurchaseDrafts() throws {
        let suiteName = "MaToolUnitTest-" + UUID().uuidString
        let defaults = try makeUserDefaultsTestSuite(named: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let draft = SponsorshipPurchaseDraft(
            festivalId: "festival", productId: .silverAnnual, name: "Sponsor",
            ownerId: nil, appAccountToken: UUID(), transactionId: "transaction"
        )
        let manager = UserDefaltsManager(defaults: defaults)
        #expect(try manager.loadSponsorshipPurchaseDrafts().isEmpty)
        try manager.saveSponsorshipPurchaseDrafts([draft])
        #expect(try UserDefaltsManager(defaults: defaults).loadSponsorshipPurchaseDrafts() == [draft])
        try manager.saveSponsorshipPurchaseDrafts([])
        #expect(try manager.loadSponsorshipPurchaseDrafts().isEmpty)
    }

    @Test("UserDefaultsManagerは専用Suiteへ各選択項目と許可フラグを保存する")
    func managerPersistsAllSelectionsInAnIsolatedSuite() throws {
        let suiteName = "MaToolUnitTest-" + UUID().uuidString
        let defaults = try makeUserDefaultsTestSuite(named: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let manager = UserDefaltsManager(defaults: defaults)

        #expect(manager.defaultFestivalId == nil)
        #expect(manager.defaultDistrictId == nil)
        #expect(!manager.hasRequestedAlwaysLocationPermission)

        manager.saveDefaultFestivalId("festival-1")
        manager.saveDefaultDistrictId("district-1")
        manager.saveHasRequestedAlwaysLocationPermission(true)

        #expect(manager.defaultFestivalId == "festival-1")
        #expect(manager.defaultDistrictId == "district-1")
        #expect(manager.hasRequestedAlwaysLocationPermission)

        let reloaded = UserDefaltsManager(defaults: defaults)
        #expect(reloaded.defaultFestivalId == "festival-1")
        #expect(reloaded.defaultDistrictId == "district-1")
        #expect(reloaded.hasRequestedAlwaysLocationPermission)

        manager.saveDefaultFestivalId(nil)
        manager.saveDefaultDistrictId(nil)
        manager.saveHasRequestedAlwaysLocationPermission(false)
        #expect(reloaded.defaultFestivalId == nil)
        #expect(reloaded.defaultDistrictId == nil)
        #expect(!reloaded.hasRequestedAlwaysLocationPermission)
    }

    @Test("Managerで扱うキーは既存の保存形式を維持する")
    func managerKeepsExistingStorageKeys() {
        #expect(UserDefaltsManager.Key.defaultFestivalId.rawValue == "region")
        #expect(UserDefaltsManager.Key.defaultDistrictId.rawValue == "district")
        #expect(
            UserDefaltsManager.Key.hasRequestedAlwaysLocationPermission.rawValue
                == "hasRequestedAlwaysLocationPermission")
    }

    #if DEBUG
        @Test("Debug API環境と任意のステージ名を保存・削除する")
        func managerPersistsDebugAPISelection() throws {
            let suiteName = "MaToolUnitTest-" + UUID().uuidString
            let defaults = try makeUserDefaultsTestSuite(named: suiteName)
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let manager = UserDefaltsManager(defaults: defaults)

            #expect(manager.debugAPIEnvironment == nil)
            #expect(manager.debugAPICustomStage == nil)
            manager.saveDebugAPIEnvironment(.dev)
            manager.saveDebugAPICustomStage("feature-stage")
            #expect(manager.debugAPIEnvironment == .dev)
            #expect(manager.debugAPICustomStage == "feature-stage")

            manager.saveDebugAPIEnvironment(nil)
            manager.saveDebugAPICustomStage(nil)
            #expect(manager.debugAPIEnvironment == nil)
            #expect(manager.debugAPICustomStage == nil)
        }
    #endif
}
