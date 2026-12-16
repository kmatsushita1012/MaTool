import ComposableArchitecture
import Dependencies
import Shared
import Testing
@testable import iOSApp

struct SelectDistrictUseCaseTests {
    @Test("地区選択はDataFetcherのレスポンスでAppStateを更新する")
    func 地区選択時に取得結果をAppStateへ反映する() async throws {
        let festival = Festival(
            id: "festival",
            name: "Festival",
            subname: "Festival",
            base: Coordinate(latitude: 35, longitude: 139)
        )
        let district = District(id: "district", name: "District", festivalId: festival.id)
        let edition = Edition(id: "edition", festivalId: festival.id, year: 2026)
        let currentPeriod = Period(
            id: "current-period",
            editionId: edition.id,
            date: SimpleDate(year: 2026, month: 10, day: 3),
            start: SimpleTime(hour: 9, minute: 0),
            end: SimpleTime(hour: 17, minute: 0)
        )
        let route = Route(
            id: "current-route",
            districtId: district.id,
            periodId: currentPeriod.id,
            visibility: .admin
        )
        let response = LaunchDistrictPack(
            editionId: edition.id,
            performances: [],
            routes: [route],
            points: [],
            passages: [],
            currentRouteId: route.id
        )
        let festivalPack = LaunchFestivalPack(
            festival: festival,
            edition: edition,
            districts: [district],
            periods: [currentPeriod],
            locations: [],
            checkpoints: [],
            hazardSections: []
        )
        let appState = Shared<AppState?>(
            value: AppState(
                festivalPack: festivalPack
            ))
        let dataFetcher = SceneDataFetcherSpy(response: response, festivalPack: festivalPack)
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[SceneDataFetcherKey.self] = dataFetcher
            $0[UserDefaltsManagerKey.self] = DefaultUserDefaultsSpy()
        } operation: {
            SelectDistrictUseCase()
        }

        let selectedRouteId = try await useCase(districtId: district.id, appState: appState)

        #expect(selectedRouteId == .selected(route.id))
        #expect(await dataFetcher.districtLaunchCallCount() == 1)
        #expect(appState.wrappedValue?.districtState?.districtId == district.id)
        #expect(appState.wrappedValue?.districtState?.routes == [route])
        #expect(appState.wrappedValue?.festivalState.edition?.year == 2026)
        #expect(appState.wrappedValue?.festivalState.periods == [currentPeriod])
        #expect(appState.wrappedValue?.routeState?.route == route)
        #expect(appState.wrappedValue?.routeState?.points.isEmpty == true)
        #expect(appState.wrappedValue?.routeState?.passages.isEmpty == true)
    }
    @Test("地区選択解除は既定地区と画面の地区・ルート状態を消去する")
    func clearSelectedDistrict() async throws {
        let defaults = DefaultUserDefaultsSpy(festivalId: "festival", districtId: "district")
        let state = Shared<AppState?>(
            value: AppStateFixture.state(
                routes: [AppStateFixture.route()], currentRouteId: "route"
            ))
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[UserDefaltsManagerKey.self] = defaults
        } operation: {
            SelectDistrictUseCase()
        }

        let routeId = try await useCase(districtId: nil, appState: state)

        #expect(routeId == .selected(nil))
        #expect(defaults.defaultDistrictId == nil)
        #expect(state.wrappedValue?.districtState == nil)
        #expect(state.wrappedValue?.routeState == nil)
    }

    @Test("画面状態がない場合でも取得結果のルートIDと既定地区を保存する")
    func selectingDistrictWithoutAppState() async throws {
        let route = AppStateFixture.route()
        let pack = LaunchDistrictPack(
            performances: [], routes: [route], points: [],
            passages: [], currentRouteId: route.id
        )
        let fetcher = SceneDataFetcherSpy(response: pack)
        let defaults = DefaultUserDefaultsSpy()
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[SceneDataFetcherKey.self] = fetcher
            $0[UserDefaltsManagerKey.self] = defaults
        } operation: {
            SelectDistrictUseCase()
        }

        let routeId = try await useCase(districtId: "district", appState: nil)

        #expect(routeId == .selected("route"))
        #expect(defaults.defaultDistrictId == "district")
        #expect(await fetcher.districtLaunchCallCount() == 1)
    }

    @Test("参加町一覧にない地区は祭全体へ戻し保存済み選択を解除する")
    func unavailableDistrictClearsSelection() async throws {
        let pack = LaunchDistrictPack(
            performances: [], routes: [], points: [],
            passages: [], currentRouteId: nil
        )
        let fetcher = SceneDataFetcherSpy(response: pack)
        let defaults = DefaultUserDefaultsSpy(districtId: "old")
        let state = Shared<AppState?>(value: AppStateFixture.state())
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[SceneDataFetcherKey.self] = fetcher
            $0[UserDefaltsManagerKey.self] = defaults
        } operation: {
            SelectDistrictUseCase()
        }

        let result = try await useCase(districtId: "missing", appState: state)

        #expect(result == .unavailable)
        #expect(defaults.defaultDistrictId == nil)
        #expect(state.wrappedValue?.districtState == nil)
    }

    @Test("地区の読み込み失敗時には既定地区を更新せずエラーを返す")
    func failedDistrictLookupPropagatesError() async {
        let defaults = DefaultUserDefaultsSpy(districtId: "previous")
        let state = Shared<AppState?>(value: AppStateFixture.state())
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[SceneDataFetcherKey.self] = MissingSceneDataFetcherSpy()
            $0[UserDefaltsManagerKey.self] = defaults
        } operation: {
            SelectDistrictUseCase()
        }

        await #expect(throws: AppError.self) {
            try await useCase(districtId: "district", appState: state)
        }
        #expect(defaults.defaultDistrictId == "previous")
    }

    @Test("地区選択時にログイン許可がなくなったら位置共有を止めゲスト祭典へ戻す")
    func selectingDistrictWithLoginRestrictionSignsOut() async throws {
        let festivalPack = LaunchFestivalPack(
            festival: AppStateFixture.festival(), edition: nil,
            districts: [AppStateFixture.district()], periods: [], locations: [],
            checkpoints: [], hazardSections: [], isLoginAllowed: false
        )
        let districtPack = LaunchDistrictPack(
            performances: [], routes: [], points: [], passages: [], currentRouteId: nil
        )
        let fetcher = SceneDataFetcherSpy(response: districtPack, festivalPack: festivalPack)
        let defaults = DefaultUserDefaultsSpy(festivalId: "festival", districtId: "old-district")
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
            SelectDistrictUseCase()
        }

        let result = try await useCase(districtId: "district", appState: state)

        #expect(result == .notAllowed)
        #expect(state.wrappedValue?.festivalState.festival.id == "festival")
        #expect(state.wrappedValue?.districtState == nil)
        #expect(defaults.defaultDistrictId == nil)
        #expect(await signout.count() == 1)
        #expect(await location.stoppedIDs == ["old-district"])
    }

    @Test("古い地区選択の参加不可応答では新しいセッションをログアウトしない")
    func staleDistrictSelectionDoesNotSignOutCurrentSession() async throws {
        let festivalPack = LaunchFestivalPack(
            festival: AppStateFixture.festival(), edition: nil,
            districts: [AppStateFixture.district()], periods: [], locations: [],
            checkpoints: [], hazardSections: [], isLoginAllowed: false
        )
        let fetcher = SceneDataFetcherSpy(
            response: LaunchDistrictPack(performances: [], routes: [], points: [], passages: [], currentRouteId: nil),
            festivalPack: festivalPack
        )
        let defaults = DefaultUserDefaultsSpy(festivalId: "festival", districtId: "old-district")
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
            SelectDistrictUseCase()
        }

        let result = try await useCase(
            districtId: "district",
            appState: Shared(value: AppStateFixture.state())
        )

        #expect(result == .stale)
        #expect(await signout.count() == 0)
        #expect(await location.stoppedIDs.isEmpty)
        #expect(defaults.defaultDistrictId == "old-district")
    }

}
