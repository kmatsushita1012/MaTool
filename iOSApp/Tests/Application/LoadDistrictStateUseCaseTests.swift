import ComposableArchitecture
import Dependencies
import Shared
import Testing
@testable import iOSApp

struct LoadDistrictStateUseCaseTests {
    @Test("地区パックを取得して選択地区とルートを設定する")
    func savesFetchedDistrictPack() async throws {
        let route = AppStateFixture.route()
        let pack = LaunchDistrictPack(
            performances: [], routes: [route], points: [],
            passages: [], currentRouteId: route.id
        )
        let spy = SceneDataFetcherSpy(response: pack)
        let state = Shared<AppState?>(value: AppStateFixture.state())
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[SceneDataFetcherKey.self] = spy
        } operation: {
            LoadDistrictStateUseCase()
        }

        let returned = try await useCase(districtId: "district", appState: state)

        #expect(returned == .loaded(pack))
        #expect(state.wrappedValue?.districtState?.districtId == "district")
        #expect(state.wrappedValue?.routeState?.route.id == route.id)
        #expect(await spy.districtLaunchCallCount() == 1)
    }

    @Test("地区パックを取得しても現在の地区が存在しなければ反映しない")
    func unknownDistrictDoesNotCreateLocalState() async throws {
        let route = AppStateFixture.route()
        let pack = LaunchDistrictPack(
            performances: [], routes: [route], points: [],
            passages: [], currentRouteId: route.id
        )
        let spy = SceneDataFetcherSpy(response: pack)
        let state = Shared<AppState?>(value: AppStateFixture.state(selectedDistrictId: nil))
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[SceneDataFetcherKey.self] = spy
        } operation: {
            LoadDistrictStateUseCase()
        }

        let result = try await useCase(districtId: "unknown", periodId: nil, appState: state)

        #expect(result == .unavailable)
        #expect(state.wrappedValue?.districtState == nil)
        #expect(state.wrappedValue?.routeState == nil)
    }

    @Test("nilのAppStateでも取得要求は実行するがローカル状態は作らない")
    func nilAppStateIsNotRecreated() async throws {
        let pack = LaunchDistrictPack(
            performances: [], routes: [], points: [], passages: [],
            currentRouteId: nil
        )
        let spy = SceneDataFetcherSpy(response: pack)
        let state = Shared<AppState?>(value: nil)
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[SceneDataFetcherKey.self] = spy
        } operation: {
            LoadDistrictStateUseCase()
        }

        let protocolUseCase: any LoadDistrictStateUseCaseProtocol = useCase
        _ = try await protocolUseCase(districtId: "district", appState: state)

        #expect(state.wrappedValue == nil)
        #expect(await spy.districtLaunchCallCount() == 1)
    }

    @Test("町の読込中にログインが無効化されたら位置共有を止めゲストへ戻す")
    func loginRestrictionDuringDistrictLoadStopsTracking() async throws {
        let festivalPack = LaunchFestivalPack(
            festival: AppStateFixture.festival(), edition: nil,
            districts: [AppStateFixture.district()], periods: [], locations: [],
            checkpoints: [], hazardSections: [], isLoginAllowed: false
        )
        let districtPack = LaunchDistrictPack(
            performances: [], routes: [], points: [], passages: [], currentRouteId: nil
        )
        let fetcher = SceneDataFetcherSpy(response: districtPack, festivalPack: festivalPack)
        let defaults = DefaultUserDefaultsSpy(festivalId: "festival", districtId: "district")
        let signout = SignInSignOutSpy()
        let location = LocationUsecaseSpy()
        var auth = AuthProviderSpy().client
        auth.signOut = { await signout.record() }
        let state = Shared<AppState?>(value: AppStateFixture.state())
        let useCase = withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[SceneDataFetcherKey.self] = fetcher
            $0[UserDefaltsManagerKey.self] = defaults
            $0.locationUsecase = location
            $0[SceneSessionCoordinatorKey.self] = SceneSessionCoordinatorSpy(isCurrent: true)
        } operation: {
            LoadDistrictStateUseCase()
        }

        let result = try await useCase(districtId: "district", appState: state)

        #expect(result == .notAllowed)
        #expect(state.wrappedValue?.festivalState.festival.id == "festival")
        #expect(state.wrappedValue?.districtState == nil)
        #expect(defaults.defaultDistrictId == nil)
        #expect(await signout.count() == 1)
        #expect(await location.stoppedIDs == ["district"])
    }

    @Test("古い町読込の参加不可応答では新しいセッションをログアウトしない")
    func staleLoginRestrictionDoesNotSignOutCurrentSession() async throws {
        let festivalPack = LaunchFestivalPack(
            festival: AppStateFixture.festival(), edition: nil,
            districts: [AppStateFixture.district()], periods: [], locations: [],
            checkpoints: [], hazardSections: [], isLoginAllowed: false
        )
        let fetcher = SceneDataFetcherSpy(
            response: LaunchDistrictPack(performances: [], routes: [], points: [], passages: [], currentRouteId: nil),
            festivalPack: festivalPack
        )
        let defaults = DefaultUserDefaultsSpy(festivalId: "festival", districtId: "district")
        let signout = SignInSignOutSpy()
        let location = LocationUsecaseSpy()
        var auth = AuthProviderSpy().client
        auth.signOut = { await signout.record() }
        let useCase = withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[SceneDataFetcherKey.self] = fetcher
            $0[UserDefaltsManagerKey.self] = defaults
            $0.locationUsecase = location
            $0[SceneSessionCoordinatorKey.self] = SceneSessionCoordinatorSpy(isCurrent: false)
        } operation: {
            LoadDistrictStateUseCase()
        }

        let result = try await useCase(districtId: "district", appState: Shared(value: AppStateFixture.state()))

        #expect(result == .stale)
        #expect(await signout.count() == 0)
        #expect(await location.stoppedIDs.isEmpty)
        #expect(defaults.defaultDistrictId == "district")
    }
}
