import ComposableArchitecture
import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct SignOutUseCaseTests {
    @Test("ログアウト成功時は保存済み選択からBE情報を再取得して新しいAppStateを構築する")
    func rebuildsAppStateFromSelectedFestivalAndDistrict() async throws {
        let fixture = SignOutFixture()
        let appState = Shared<AppState?>(value: fixture.oldAppState)
        let userDefaults = DefaultUserDefaultsSpy(
            festivalId: fixture.festival.id,
            districtId: fixture.district.id
        )
        let dataFetcher = SignOutSceneDataFetcherSpy(
            festivalPack: fixture.festivalPack,
            districtPack: fixture.districtPack
        )
        let sessionCoordinator = SceneSessionCoordinatorSpy()
        let initializeSpy = AuthProviderInitializeSpy()
        var authProvider = AuthProviderSpy().client
        authProvider.initialize = { initializeSpy.record() }
        authProvider.signOut = {}
        let launchState = try await withDependencies {
            $0.installTestSpies()
            $0.authProvider = authProvider
            $0[UserDefaltsManagerKey.self] = userDefaults
            $0[SceneDataFetcherKey.self] = dataFetcher
            $0[SceneSessionCoordinatorKey.self] = sessionCoordinator
        } operation: {
            try await SignOutUseCase()(appState: appState)
        }

        let rebuiltState = try #require(appState.wrappedValue)
        #expect(launchState == .district(.guest, fixture.route.id))
        #expect(initializeSpy.callCount == 0)
        #expect(Set(await dataFetcher.requests) == Set([
            "festivalFromDistrict:\(fixture.district.id)",
            "district:\(fixture.district.id):period:nil"
        ]))
        #expect(await sessionCoordinator.sessionStarts == 1)
        #expect(rebuiltState.sessionId != fixture.oldAppState.sessionId)
        #expect(rebuiltState.districtLoadRequestId != fixture.oldAppState.districtLoadRequestId)
        #expect(rebuiltState.routeLoadRequestId != fixture.oldAppState.routeLoadRequestId)
        #expect(rebuiltState.festivalState == FestivalState(fixture.festivalPack))
        #expect(rebuiltState.districtState?.districtId == fixture.district.id)
        #expect(rebuiltState.districtState?.routes == [fixture.route])
        #expect(rebuiltState.routeState?.route == fixture.route)
        #expect(rebuiltState.routeState?.points == [fixture.point])
        #expect(rebuiltState.festivalState.festival.name == "取得し直した祭典")
        #expect(rebuiltState.festivalState.checkpoints == fixture.festivalPack.checkpoints)
        #expect(rebuiltState.festivalState.hazardSections == fixture.festivalPack.hazardSections)
    }

    @Test("BE設定取得失敗時は旧AppStateを残さずエラー画面状態を返す")
    func clearsOldAppStateWhenLaunchDataFetchFails() async throws {
        let fixture = SignOutFixture()
        let appState = Shared<AppState?>(value: fixture.oldAppState)
        let userDefaults = DefaultUserDefaultsSpy(
            festivalId: fixture.festival.id,
            districtId: fixture.district.id
        )
        let dataFetcher = SignOutSceneDataFetcherSpy(
            festivalPack: fixture.festivalPack,
            districtPack: fixture.districtPack,
            failsDistrictLaunch: true
        )
        let initializeSpy = AuthProviderInitializeSpy()
        var authProvider = AuthProviderSpy().client
        authProvider.initialize = { initializeSpy.record() }
        authProvider.signOut = {}
        let launchState = try await withDependencies {
            $0.installTestSpies()
            $0.authProvider = authProvider
            $0[UserDefaltsManagerKey.self] = userDefaults
            $0[SceneDataFetcherKey.self] = dataFetcher
        } operation: {
            try await SignOutUseCase()(appState: appState)
        }

        #expect(isError(launchState))
        #expect(initializeSpy.callCount == 0)
        #expect(appState.wrappedValue == nil)
        #expect(Set(await dataFetcher.requests) == Set([
            "festivalFromDistrict:\(fixture.district.id)",
            "district:\(fixture.district.id):period:nil"
        ]))
    }

    @Test("一致する現行トークンの401は地区共有を停止して祭典ゲストへ戻す")
    func forcedSignOutClearsDistrictForCurrentExpiredToken() async {
        let fixture = SignOutFixture()
        let appState = Shared<AppState?>(value: fixture.oldAppState)
        let defaults = DefaultUserDefaultsSpy(
            festivalId: fixture.oldAppState.festivalState.festival.id,
            districtId: fixture.oldAppState.districtState?.districtId
        )
        let sessionCoordinator = SceneSessionCoordinatorSpy(isCurrent: true)
        let signout = SignInSignOutSpy()
        let location = LocationUsecaseSpy()
        var auth = AuthProviderSpy().client
        auth.getTokens = { "expired-token" }
        auth.signOut = { await signout.record() }
        let useCase = withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[UserDefaltsManagerKey.self] = defaults
            $0[SceneSessionCoordinatorKey.self] = sessionCoordinator
            $0.locationUsecase = location
        } operation: { SignOutUseCase() }

        let result = await useCase.forceSignOut(
            appState: appState,
            expectedSessionId: fixture.oldAppState.sessionId,
            accessTokenFingerprint: AuthenticationExpiredEvent.fingerprint(for: "expired-token")
        )

        #expect(result == .completed(.festival(.guest)))
        #expect(appState.wrappedValue?.districtState == nil)
        #expect(appState.wrappedValue?.routeState == nil)
        #expect(appState.wrappedValue?.sessionId != fixture.oldAppState.sessionId)
        #expect(defaults.defaultFestivalId == fixture.oldAppState.festivalState.festival.id)
        #expect(defaults.defaultDistrictId == nil)
        #expect(await signout.count() == 1)
        #expect(await location.stoppedIDs == [fixture.oldAppState.districtState?.districtId])
    }

    @Test("古いトークンの401イベントは現行セッションをログアウトしない")
    func forcedSignOutIgnoresExpiredTokenFromOlderSession() async {
        let fixture = SignOutFixture()
        let originalState = fixture.oldAppState
        let appState = Shared<AppState?>(value: originalState)
        let signout = SignInSignOutSpy()
        let location = LocationUsecaseSpy()
        var auth = AuthProviderSpy().client
        auth.getTokens = { "current-token" }
        auth.signOut = { await signout.record() }
        let useCase = withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[SceneSessionCoordinatorKey.self] = SceneSessionCoordinatorSpy(isCurrent: true)
            $0.locationUsecase = location
        } operation: { SignOutUseCase() }

        let result = await useCase.forceSignOut(
            appState: appState,
            expectedSessionId: originalState.sessionId,
            accessTokenFingerprint: AuthenticationExpiredEvent.fingerprint(for: "expired-token")
        )

        #expect(result == .ignored)
        #expect(appState.wrappedValue == originalState)
        #expect(await signout.count() == 0)
        #expect(await location.stoppedIDs.isEmpty)
    }

    @Test("Coordinatorで失効したセッションの401はログアウトしない")
    func forcedSignOutIgnoresSupersededSession() async {
        let fixture = SignOutFixture()
        let appState = Shared<AppState?>(value: fixture.oldAppState)
        let signout = SignInSignOutSpy()
        var auth = AuthProviderSpy().client
        auth.getTokens = { "expired-token" }
        auth.signOut = { await signout.record() }
        let useCase = withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[SceneSessionCoordinatorKey.self] = SceneSessionCoordinatorSpy(isCurrent: false)
        } operation: { SignOutUseCase() }

        let result = await useCase.forceSignOut(
            appState: appState,
            expectedSessionId: fixture.oldAppState.sessionId,
            accessTokenFingerprint: AuthenticationExpiredEvent.fingerprint(for: "expired-token")
        )

        #expect(result == .ignored)
        #expect(appState.wrappedValue == fixture.oldAppState)
        #expect(await signout.count() == 0)
    }

    @Test("認証ログアウト失敗時はAppStateを変更せずBEを呼ばない")
    func preservesAppStateWhenAuthenticationRemovalFails() async throws {
        let fixture = SignOutFixture()
        let appState = Shared<AppState?>(value: fixture.oldAppState)
        let dataFetcher = SignOutSceneDataFetcherSpy(
            festivalPack: fixture.festivalPack,
            districtPack: fixture.districtPack
        )
        let initializeSpy = AuthProviderInitializeSpy()
        var authProvider = AuthProviderSpy().client
        authProvider.initialize = { initializeSpy.record() }
        authProvider.signOut = { throw SignOutFixtureError.failed }
        await #expect(throws: SignOutFixtureError.failed) {
            try await withDependencies {
            $0.installTestSpies()
            $0.authProvider = authProvider
            $0[SceneDataFetcherKey.self] = dataFetcher
            } operation: {
                try await SignOutUseCase()(appState: appState)
            }
        }

        #expect(appState.wrappedValue == fixture.oldAppState)
        #expect(initializeSpy.callCount == 0)
        #expect(await dataFetcher.requests.isEmpty)
    }


    @Test("祭典未選択時のログアウトはOnboardingに戻りAppStateを削除する")
    func noFestivalSelectionReturnsOnboarding() async throws {
        let fixture = SignOutFixture()
        let appState = Shared<AppState?>(value: fixture.oldAppState)
        let defaults = DefaultUserDefaultsSpy()
        var auth = AuthProviderSpy().client
        auth.signOut = {}
        let result = try await withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[UserDefaltsManagerKey.self] = defaults
        } operation: {
            try await SignOutUseCase()(appState: appState)
        }

        #expect(result == .onboarding)
        #expect(appState.wrappedValue == nil)
    }

    @Test("地区の選択がない場合は祭典だけを再読込してゲスト表示に戻る")
    func festivalOnlyRestoresGuestSession() async throws {
        let fixture = SignOutFixture()
        let appState = Shared<AppState?>(value: fixture.oldAppState)
        let defaults = DefaultUserDefaultsSpy(festivalId: fixture.festival.id)
        let fetcher = SignOutSceneDataFetcherSpy(
            festivalPack: fixture.festivalPack, districtPack: fixture.districtPack
        )
        var auth = AuthProviderSpy().client
        auth.signOut = {}

        let result = try await withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[UserDefaltsManagerKey.self] = defaults
            $0[SceneDataFetcherKey.self] = fetcher
        } operation: {
            try await SignOutUseCase()(appState: appState)
        }

        #expect(result == .festival(.guest))
        #expect(appState.wrappedValue?.festivalState.festival == fixture.festival)
        #expect(appState.wrappedValue?.districtState == nil)
        #expect(await fetcher.requests == ["festival:\(fixture.festival.id)"])
    }

    @Test("既定の祭典が削除済みの場合は既定選択を解除してOnboardingへ戻る")
    func notFoundClearsStoredFestivalAndDistrict() async throws {
        let fixture = SignOutFixture()
        let appState = Shared<AppState?>(value: fixture.oldAppState)
        let defaults = DefaultUserDefaultsSpy(
            festivalId: fixture.festival.id, districtId: fixture.district.id
        )
        var auth = AuthProviderSpy().client
        auth.signOut = {}

        let result = try await withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[UserDefaltsManagerKey.self] = defaults
            $0[SceneDataFetcherKey.self] = MissingSceneDataFetcherSpy()
        } operation: {
            try await SignOutUseCase()(appState: appState)
        }

        #expect(result == .onboarding)
        #expect(defaults.defaultFestivalId == nil)
        #expect(defaults.defaultDistrictId == nil)
        #expect(appState.wrappedValue == nil)
    }

    @Test("再読込中に新しいセッションが始まった場合は古い結果を無視してLoadingを返す")
    func supersededResponseIsIgnored() async throws {
        let fixture = SignOutFixture()
        let coordinator = SceneSessionCoordinatorSpy()
        let appState = Shared<AppState?>(value: fixture.oldAppState)
        let fetcher = SupersedingLogoutFetcherSpy(
            response: fixture.festivalPack,
            sessionCoordinator: coordinator
        )
        var auth = AuthProviderSpy().client
        auth.signOut = {}

        let result = try await withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[UserDefaltsManagerKey.self] = DefaultUserDefaultsSpy(
                festivalId: fixture.festival.id
            )
            $0[SceneDataFetcherKey.self] = fetcher
            $0[SceneSessionCoordinatorKey.self] = coordinator
        } operation: {
            try await SignOutUseCase()(appState: appState)
        }

        #expect(result == .loading)
        #expect(appState.wrappedValue == nil)
    }

    private func isError(_ launchState: LaunchState) -> Bool {
        if case .error = launchState { return true }
        return false
    }
}

private struct SignOutFixture {
    let festival: Festival
    let district: District
    let route: Route
    let point: Point
    let festivalPack: LaunchFestivalPack
    let districtPack: LaunchDistrictPack
    let oldAppState: AppState

    init() {
        festival = Festival(
            id: "selected-festival",
            name: "取得し直した祭典",
            subname: "Fresh Festival",
            base: Coordinate(latitude: 35.1, longitude: 139.1)
        )
        district = District(id: "selected-district", name: "取得し直した町", festivalId: festival.id)
        let edition = Edition(id: "selected-edition", festivalId: festival.id, year: 2026)
        let period = Period(id: "selected-period", editionId: edition.id, date: .now)
        route = Route(id: "new-route", districtId: district.id, periodId: period.id)
        point = Point(id: "new-point", routeId: route.id, coordinate: festival.base)
        festivalPack = LaunchFestivalPack(
            festival: festival,
            edition: edition,
            districts: [district],
            periods: [period],
            locations: [],
            checkpoints: [],
            hazardSections: []
        )
        districtPack = LaunchDistrictPack(
            editionId: edition.id,
            performances: [],
            routes: [route],
            points: [point],
            passages: [],
            currentRouteId: route.id
        )

        let staleFestival = Festival(
            id: "old-festival",
            name: "古い祭典",
            subname: "Old Festival",
            base: Coordinate(latitude: 36, longitude: 140)
        )
        let staleDistrict = District(id: "old-district", name: "古い町", festivalId: staleFestival.id)
        let staleEdition = Edition(id: "old-edition", festivalId: staleFestival.id, year: 2025)
        let stalePeriod = Period(id: "old-period", editionId: staleEdition.id, date: .now)
        let staleRoute = Route(id: "old-route", districtId: staleDistrict.id, periodId: stalePeriod.id)
        let stalePoint = Point(id: "old-point", routeId: staleRoute.id, coordinate: staleFestival.base)
        let staleFestivalState = FestivalState(
            LaunchFestivalPack(
                festival: staleFestival,
                edition: staleEdition,
                districts: [staleDistrict],
                periods: [stalePeriod],
                locations: [],
                checkpoints: [],
                hazardSections: []
            ),
        )
        oldAppState = AppState(
            festivalState: staleFestivalState,
            districtState: DistrictState(
                districtId: staleDistrict.id,
                pack: LaunchDistrictPack(
                    performances: [],
                    routes: [staleRoute],
                    points: [stalePoint],
                    passages: [],
                    currentRouteId: staleRoute.id
                )
            ),
            routeState: RouteState(route: staleRoute, points: [stalePoint], passages: [])
        )
    }
}

private enum SignOutFixtureError: Error {
    case failed
}

private struct SupersedingLogoutFetcherSpy: SceneDataFetcherProtocol {
    let response: LaunchFestivalPack
    let sessionCoordinator: SceneSessionCoordinatorSpy

    func launchFestival(festivalId: Festival.ID) async throws -> LaunchFestivalPack {
        _ = await sessionCoordinator.beginSession()
        return response
    }

    func launchFestival(districtId: District.ID) async throws -> LaunchFestivalPack {
        throw CancellationError()
    }

    func launchDistrict(districtId: District.ID, periodId: Period.ID?) async throws -> LaunchDistrictPack {
        throw CancellationError()
    }
}
