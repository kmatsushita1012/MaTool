import ComposableArchitecture
import Dependencies
import Testing
@testable import iOSApp

struct DebugMenuFeatureTests {
    @Test("保存値がない場合は開発環境と空のステージを初期値にする")
    @MainActor
    func stateUsesDefaultsWhenNoDebugSettingsAreSaved() {
        let userDefaults = DefaultUserDefaultsSpy()
        let state = withDependencies {
            $0[UserDefaltsManagerKey.self] = userDefaults
        } operation: {
            DebugMenuFeature.State()
        }

        #expect(state.apiEnvironment == .dev)
        #expect(state.customStage.isEmpty)
    }

    @Test("保存値を読み込み、入力変更を永続化して閉じる")
    @MainActor
    func stateLoadsAndPersistsDebugSettingsAndDismisses() async {
        let userDefaults = DefaultUserDefaultsSpy()
        userDefaults.saveDebugAPIEnvironment(.prod)
        userDefaults.saveDebugAPICustomStage("preview")
        let initialState = withDependencies {
            $0[UserDefaltsManagerKey.self] = userDefaults
        } operation: {
            DebugMenuFeature.State()
        }
        let store = TestStore(initialState: initialState) {
            DebugMenuFeature()
        } withDependencies: {
            $0[UserDefaltsManagerKey.self] = userDefaults
        }

        await store.send(.binding(.set(\.apiEnvironment, .custom))) {
            $0.apiEnvironment = .custom
        }
        await store.send(.binding(.set(\.customStage, "staging"))) {
            $0.customStage = "staging"
        }
        await store.send(.binding(.set(\.self, store.state)))
        await store.send(.closeTapped)
        await store.finish()

        #expect(userDefaults.debugAPIEnvironment == .custom)
        #expect(userDefaults.debugAPICustomStage == "staging")
        #expect(Array(userDefaults.calls.suffix(2)) == ["saveDebugAPIEnvironment", "saveDebugAPICustomStage"])
    }
}
