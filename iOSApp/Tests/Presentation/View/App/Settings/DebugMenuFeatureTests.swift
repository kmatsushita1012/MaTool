import ComposableArchitecture
import Dependencies
import Testing
@testable import iOSApp

struct DebugMenuFeatureTests {
    @Test("保存済み設定を読み込み、API環境とカスタムステージを永続化する")
    @MainActor
    func loadsAndPersistsDebugAPISettings() async {
        let userDefaults = DefaultUserDefaultsSpy()
        let initial = withDependencies {
            $0[UserDefaltsManagerKey.self] = userDefaults
            $0.debugAPISettingsUseCase = DebugAPISettingsUseCase()
        } operation: {
            DebugMenuFeature.State()
        }
        let store = TestStore(initialState: initial) {
            DebugMenuFeature()
        } withDependencies: {
            $0[UserDefaltsManagerKey.self] = userDefaults
            $0.debugAPISettingsUseCase = DebugAPISettingsUseCase()
        }

        #expect(store.state.apiEnvironment == .dev)
        #expect(store.state.customStage.isEmpty)
        await store.send(.binding(.set(\.apiEnvironment, .custom))) {
            $0.apiEnvironment = .custom
        }
        await store.send(.binding(.set(\.customStage, "/preview/"))) {
            $0.customStage = "/preview/"
        }
        #expect(userDefaults.debugAPIEnvironment == .custom)
        #expect(userDefaults.debugAPICustomStage == "/preview/")
        #expect(userDefaults.calls == ["saveDebugAPIEnvironment", "saveDebugAPICustomStage"])
        await store.finish()
    }

    @Test("閉じる操作はdismissを要求する")
    @MainActor
    func closeRequestsDismiss() async {
        var dismissCount = 0
        let userDefaults = DefaultUserDefaultsSpy()
        let initial = withDependencies {
            $0[UserDefaltsManagerKey.self] = userDefaults
            $0.debugAPISettingsUseCase = DebugAPISettingsUseCase()
        } operation: {
            DebugMenuFeature.State()
        }
        let store = TestStore(initialState: initial) {
            DebugMenuFeature()
        } withDependencies: {
            $0[UserDefaltsManagerKey.self] = userDefaults
            $0.debugAPISettingsUseCase = DebugAPISettingsUseCase()
            $0.dismiss = DismissEffect { dismissCount += 1 }
        }

        await store.send(.closeTapped)
        #expect(dismissCount == 1)
        await store.finish()
    }
}
