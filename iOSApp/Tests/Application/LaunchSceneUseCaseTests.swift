import ComposableArchitecture
import Dependencies
import Shared
import Testing
@testable import iOSApp

struct LaunchSceneUseCaseTests {
    private func festivalPack(
        districts: [District] = [AppStateFixture.district()],
        isLoginAllowed: Bool = true
    ) -> LaunchFestivalPack {
        LaunchFestivalPack(
            festival: AppStateFixture.festival(),
            edition: nil,
            districts: districts,
            periods: [AppStateFixture.period()],
            locations: [], checkpoints: [], hazardSections: [],
            isLoginAllowed: isLoginAllowed
        )
    }

    private func districtPack() -> LaunchDistrictPack {
        let route = AppStateFixture.route()
        return LaunchDistrictPack(
            editionId: nil,
            performances: [], routes: [route], points: [],
            passages: [], currentRouteId: route.id
        )
    }

    private func festivalPack(edition: Edition) -> LaunchFestivalPack {
        LaunchFestivalPack(
            festival: AppStateFixture.festival(),
            edition: edition,
            districts: [AppStateFixture.district()],
            periods: [],
            locations: [],
            checkpoints: [],
            hazardSections: []
        )
    }

    private func districtPack(editionID: Edition.ID) -> LaunchDistrictPack {
        let route = AppStateFixture.route()
        return LaunchDistrictPack(
            editionId: editionID,
            performances: [],
            routes: [route],
            points: [],
            passages: [],
            currentRouteId: route.id
        )
    }

    @Test("祭典未選択でも認証状態を読み取ってOnboardingを返す")
    func noSelectionOpensOnboarding() async {
        let initialization = AuthProviderInitializeSpy()
        let roleLookup = AuthProviderRoleLookupSpy(role: .guest)
        var auth = AuthProviderSpy().client
        auth.initialize = { initialization.record() }
        auth.getUserRole = { await roleLookup.call() }
        let defaults = DefaultUserDefaultsSpy()
        let state = Shared<AppState?>(value: AppStateFixture.state())
        let useCase = withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[UserDefaltsManagerKey.self] = defaults
            $0[AppStatusClientKey.self] = AppStatusClientSpy()
        } operation: {
            LaunchSceneUseCase()
        }

        let (launchState, status) = await useCase(appState: state)

        #expect(launchState == .onboarding)
        #expect(status == nil)
        #expect(initialization.callCount == 1)
        #expect(await roleLookup.callCount() == 1)
        #expect(state.wrappedValue == nil)
    }

    @Test("祭典選択済みでは祭典パックを取得してAppStateを構築する")
    func festivalSelectionRestoresPublicMap() async {
        var auth = AuthProviderSpy().client
        auth.initialize = {}
        auth.getUserRole = { .guest }
        let defaults = DefaultUserDefaultsSpy(festivalId: "festival")
        let fetcher = SignInSceneDataFetcherSpy(
            festivalPack: festivalPack(), districtPack: districtPack()
        )
        let state = Shared<AppState?>(value: nil)
        let useCase = withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[UserDefaltsManagerKey.self] = defaults
            $0[SceneDataFetcherKey.self] = fetcher
            $0[AppStatusClientKey.self] = AppStatusClientSpy()
        } operation: {
            LaunchSceneUseCase()
        }

        let (launchState, _) = await useCase(appState: state)

        #expect(launchState == .festival(.guest))
        #expect(state.wrappedValue?.festivalState.festival.id == "festival")
        #expect(state.wrappedValue?.districtState == nil)
        #expect(await fetcher.requestedResources() == ["festival"])
    }

    @Test("既定地区が存在すると祭典と地区パックから選択ルートを復元する")
    func districtSelectionRestoresCurrentRoute() async {
        var auth = AuthProviderSpy().client
        auth.initialize = {}
        auth.getUserRole = { .district("district") }
        let defaults = DefaultUserDefaultsSpy(festivalId: "festival", districtId: "district")
        let fetcher = SignInSceneDataFetcherSpy(
            festivalPack: festivalPack(), districtPack: districtPack()
        )
        let state = Shared<AppState?>(value: nil)
        let useCase = withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[UserDefaltsManagerKey.self] = defaults
            $0[SceneDataFetcherKey.self] = fetcher
            $0[AppStatusClientKey.self] = AppStatusClientSpy()
        } operation: {
            LaunchSceneUseCase()
        }

        let (launchState, _) = await useCase(appState: state)

        #expect(launchState == .district(.district("district"), "route"))
        #expect(state.wrappedValue?.selectedDistrict?.id == "district")
        #expect(state.wrappedValue?.routeState?.route.id == "route")
        #expect(Set(await fetcher.requestedResources()) == Set(["festival", "district"]))
    }

    @Test("参加可否がない場合はサインアウトし保存済み地区を解除して祭典ゲストへ戻す")
    func disallowedLoginFallsBackToGuestFestival() async {
        let signout = SignInSignOutSpy()
        var auth = AuthProviderSpy().client
        auth.initialize = {}
        auth.getUserRole = { .district("district") }
        auth.signOut = { await signout.record() }
        let defaults = DefaultUserDefaultsSpy(festivalId: "festival", districtId: "district")
        let festivalPack = festivalPack(isLoginAllowed: false)
        let fetcher = SignInSceneDataFetcherSpy(
            festivalPack: festivalPack,
            districtPack: districtPack()
        )
        let state = Shared<AppState?>(value: nil)
        let useCase = withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[UserDefaltsManagerKey.self] = defaults
            $0[SceneDataFetcherKey.self] = fetcher
            $0[AppStatusClientKey.self] = AppStatusClientSpy()
        } operation: {
            LaunchSceneUseCase()
        }

        let (launchState, _) = await useCase(appState: state)

        #expect(launchState == .festival(.guest))
        #expect(state.wrappedValue?.festivalState.festival.id == "festival")
        #expect(state.wrappedValue?.districtState == nil)
        #expect(defaults.defaultFestivalId == "festival")
        #expect(defaults.defaultDistrictId == nil)
        #expect(await signout.count() == 1)
    }

    @Test("既定地区が参加一覧から消えていても許可済み管理ロールを維持し祭典へ戻す")
    func inactiveDistrictFallsBackToFestivalAndKeepsAdminRole() async {
        let activeDistrict = District(id: "other-district", name: "Other", festivalId: "festival")
        var auth = AuthProviderSpy().client
        auth.initialize = {}
        auth.getUserRole = { .district("district") }
        let defaults = DefaultUserDefaultsSpy(festivalId: "festival", districtId: "district")
        let fetcher = SignInSceneDataFetcherSpy(
            festivalPack: festivalPack(districts: [activeDistrict]),
            districtPack: districtPack()
        )
        let state = Shared<AppState?>(value: nil)
        let useCase = withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[UserDefaltsManagerKey.self] = defaults
            $0[SceneDataFetcherKey.self] = fetcher
            $0[AppStatusClientKey.self] = AppStatusClientSpy()
        } operation: {
            LaunchSceneUseCase()
        }

        let (launchState, _) = await useCase(appState: state)

        #expect(launchState == .festival(.district("district")))
        #expect(state.wrappedValue?.festivalState.festival.id == "festival")
        #expect(state.wrappedValue?.districtState == nil)
        #expect(defaults.defaultDistrictId == nil)
    }

    @Test("起動時のEdition不一致ではFestivalとDistrictを両方再取得してから状態を作る")
    func retriesMismatchedLaunchBeforeBuildingState() async {
        var auth = AuthProviderSpy().client
        auth.initialize = {}
        auth.getUserRole = { .guest }
        let firstEdition = Edition(id: "old", festivalId: "festival", year: 2026)
        let currentEdition = Edition(id: "current", festivalId: "festival", year: 2027)
        let fetcher = LaunchPairSequenceDataFetcherSpy(
            festivalResponses: [festivalPack(edition: firstEdition), festivalPack(edition: currentEdition)],
            districtResponses: [districtPack(editionID: currentEdition.id), districtPack(editionID: currentEdition.id)]
        )
        let state = Shared<AppState?>(value: nil)
        let useCase = withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[UserDefaltsManagerKey.self] = DefaultUserDefaultsSpy(festivalId: "festival", districtId: "district")
            $0[SceneDataFetcherKey.self] = fetcher
            $0[AppStatusClientKey.self] = AppStatusClientSpy()
        } operation: {
            LaunchSceneUseCase()
        }

        let (result, _) = await useCase(appState: state)

        #expect(result == .district(.guest, "route"))
        #expect(state.wrappedValue?.festivalState.edition?.id == currentEdition.id)
        #expect(state.wrappedValue?.districtState?.editionId == currentEdition.id)
        #expect(await fetcher.callCounts().festival == 2)
        #expect(await fetcher.callCounts().district == 2)
    }

    @Test("再取得後もEditionが不一致ならAppStateを作らない")
    func persistentLaunchMismatchDoesNotBuildState() async {
        var auth = AuthProviderSpy().client
        auth.initialize = {}
        auth.getUserRole = { .guest }
        let fetcher = LaunchPairSequenceDataFetcherSpy(
            festivalResponses: [
                festivalPack(edition: Edition(id: "festival-edition", festivalId: "festival", year: 2026))
            ],
            districtResponses: [districtPack(editionID: "district-edition")]
        )
        let state = Shared<AppState?>(value: nil)
        let useCase = withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[UserDefaltsManagerKey.self] = DefaultUserDefaultsSpy(festivalId: "festival", districtId: "district")
            $0[SceneDataFetcherKey.self] = fetcher
            $0[AppStatusClientKey.self] = AppStatusClientSpy()
        } operation: {
            LaunchSceneUseCase()
        }

        let (result, _) = await useCase(appState: state)

        if case .error = result {} else { Issue.record("Edition不一致の起動をエラーにしませんでした") }
        #expect(state.wrappedValue == nil)
        #expect(await fetcher.callCounts().festival == 2)
        #expect(await fetcher.callCounts().district == 2)
    }

    @Test("認証状態の取得に失敗してもゲストとして既定祭典を開ける")
    func roleLookupFailureFallsBackToGuest() async {
        let signout = SignInSignOutSpy()
        var auth = AuthProviderSpy().client
        auth.initialize = {}
        auth.getUserRole = { throw LaunchSceneFailure.unavailable }
        auth.signOut = { await signout.record() }
        let fetcher = SignInSceneDataFetcherSpy(
            festivalPack: festivalPack(), districtPack: districtPack()
        )
        let useCase = withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[UserDefaltsManagerKey.self] = DefaultUserDefaultsSpy(festivalId: "festival")
            $0[SceneDataFetcherKey.self] = fetcher
            $0[AppStatusClientKey.self] = AppStatusClientSpy()
        } operation: {
            LaunchSceneUseCase()
        }

        let (result, _) = await useCase(appState: nil)

        #expect(result == .festival(.guest))
        #expect(await signout.count() == 1)
    }

    @Test("認証の初期化に失敗するとAppStateを消してエラー状態を返す")
    func initializationFailureIsVisible() async {
        var auth = AuthProviderSpy().client
        auth.initialize = { throw LaunchSceneFailure.unavailable }
        let original = AppStateFixture.state()
        let state = Shared<AppState?>(value: original)
        let useCase = withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[UserDefaltsManagerKey.self] = DefaultUserDefaultsSpy(festivalId: "festival")
            $0[AppStatusClientKey.self] = AppStatusClientSpy()
        } operation: {
            LaunchSceneUseCase()
        }

        let (result, _) = await useCase(appState: state)

        if case .error(let message) = result {
            #expect(!message.isEmpty)
        } else {
            Issue.record("認証初期化失敗でエラー画面になりませんでした")
        }
        #expect(state.wrappedValue == nil)
    }

    @Test("祭典が削除済みの場合は既定選択を消してOnboardingへ戻す")
    func notFoundResetsSelection() async {
        var auth = AuthProviderSpy().client
        auth.initialize = {}
        auth.getUserRole = { .guest }
        let defaults = DefaultUserDefaultsSpy(festivalId: "festival", districtId: "district")
        let fetcher = MissingSceneDataFetcherSpy()
        let useCase = withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
            $0[UserDefaltsManagerKey.self] = defaults
            $0[SceneDataFetcherKey.self] = fetcher
            $0[AppStatusClientKey.self] = AppStatusClientSpy()
        } operation: {
            LaunchSceneUseCase()
        }

        let (result, _) = await useCase(appState: nil)

        #expect(result == .onboarding)
        #expect(defaults.defaultFestivalId == nil)
        #expect(defaults.defaultDistrictId == nil)
    }
}

private enum LaunchSceneFailure: Swift.Error {
    case unavailable
}
