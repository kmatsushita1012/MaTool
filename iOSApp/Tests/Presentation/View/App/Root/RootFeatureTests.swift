import ComposableArchitecture
import Foundation
import Shared
import Testing
@testable import iOSApp

struct RootFeatureTests {
    @Test("起動後の資格確認を現行session・祭典・年度のAppStateへ反映する")
    @MainActor
    func refreshesSponsorshipEntitlementForCurrentContext() async throws {
        let appState = Shared<AppState?>(value: AppStateFixture.state())
        let role = UserRole.advertiser("owner")
        let currentAppState = try #require(appState.wrappedValue)
        let context = try #require(currentAppState.sponsorshipEntitlementContext(for: role))
        let response = SponsorshipEntitlementResponse(editionId: context.editionId, plan: .gold)
        let usecase = SponsorshipUsecaseSpy(entitlementResponse: response)
        let mapAdUsecase = PublicMapAdUsecaseSpy()
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(role) }
        initial.map = initial.makeMapState(userRole: role)
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.sponsorshipUsecase = usecase
            $0[PublicMapAdUsecaseKey.self] = mapAdUsecase
        }
        store.exhaustivity = .off

        await store.send(.refreshSponsorshipEntitlement)
        await store.receive(.sponsorshipEntitlementReceived(context, .success(response)))

        #expect(
            appState.wrappedValue?.festivalState.sponsorshipEntitlement
                == SponsorshipEntitlement(
                    context: context,
                    plan: .gold
                ))
        #expect(await usecase.entitlementFestivalIDs == [context.festivalId])
        #expect(await mapAdUsecase.sessionPreparations == 2)
        #expect(await mapAdUsecase.preparationSuppressionValues == [true, true])
        await store.finish()
    }

    @Test("起動後に資格コンテキストが確定するとFeatureから資格確認を開始する")
    @MainActor
    func launchContextChangeRefreshesSponsorshipEntitlement() async throws {
        let appState = Shared<AppState?>(value: AppStateFixture.state())
        let guestContext = try #require(appState.wrappedValue?.sponsorshipEntitlementContext(for: .guest))
        appState.withLock {
            $0?.festivalState.sponsorshipEntitlement = SponsorshipEntitlement(context: guestContext, plan: nil)
        }
        let usecase = SponsorshipUsecaseSpy()
        var initial = RootFeature.State(appState: appState)
        initial.map = initial.makeMapState(userRole: .guest)
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.sponsorshipUsecase = usecase
        }
        store.exhaustivity = .off

        await store.send(.launchFinished(.festival(.guest), nil))
        await store.receive(.refreshSponsorshipEntitlement)
        await store.receive(
            .sponsorshipEntitlementReceived(guestContext, .success(.init(editionId: "edition", plan: nil))))

        #expect(await usecase.entitlementFestivalIDs == [guestContext.festivalId])
        await store.finish()
    }

    @Test("既に商品一覧を試行したセッションでは商品取得を重複実行しない")
    @MainActor
    func launchSkipsPreviouslyAttemptedProductLoad() async {
        let catalog = StoreCreditUsecaseSpy()
        let launch = LaunchSceneUseCaseSpy(response: (.loading, nil))
        var initial = RootFeature.State()
        initial.$storeCreditCatalog.withLock { $0.hasAttemptedLoad = true }
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.storeCreditUsecase = catalog
            $0[LaunchSceneUseCaseKey.self] = launch
        }
        store.exhaustivity = .off

        await store.send(.launch)
        await store.receive(.launchFinished(.loading, nil))

        #expect(await catalog.productLoadCount == 0)
        #expect(await launch.calls == 1)
        await store.finish()
    }

    @Test("管理者セッションの401は共通サインアウトへ進み管理画面を閉じる")
    @MainActor
    func authenticationExpirationClosesAdminDestination() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        let role = UserRole.headquarter(fixture.festival.id)
        let sessionId = fixture.appState.sessionId
        let signOut = SignOutUseCaseSpy(forcedResult: .completed(.festival(.guest)))
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(role) }
        initial.map = initial.makeMapState(userRole: role)
        initial.destination = .adminFestival(.init(fixture.festival, appState: appState))
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[SignOutUseCaseKey.self] = signOut
        }
        store.exhaustivity = .off
        let event = AuthenticationExpiredEvent(accessToken: "expired-token")

        await store.send(.authenticationExpiredReceived(event))
        await store.receive(.authenticationSignOutReceived(.completed(.festival(.guest)))) {
            $0.isAuthenticationExpiredSignOutLoading = false
            $0.$launchState.withLock { $0 = .festival(.guest) }
            $0.map = $0.makeMapState(userRole: .guest)
            $0.destination = nil
            $0.sheet = nil
        }

        let requests = await signOut.forcedSignOutRequests
        #expect(requests.count == 1)
        #expect(requests.first?.0 == sessionId)
        #expect(requests.first?.1 == event.accessTokenFingerprint)
        #expect(store.state.launchState == .festival(.guest))
        #expect(store.state.destination == nil)
        await store.finish()
    }

    @Test("クレジット商品取得失敗はカタログのエラー状態へ保存する")
    @MainActor
    func productLoadFailureIsKeptInCatalog() async {
        var initial = RootFeature.State()
        initial.$storeCreditCatalog.withLock { $0.isLoading = true }
        let store = TestStore(initialState: initial) {
            RootFeature()
        }
        let error = AppError.be(.network("offline"))

        await store.send(.storeCreditProductsReceived(.failure(error))) {
            $0.$storeCreditCatalog.withLock {
                $0.errorMessage = error.message
                $0.isLoading = false
            }
        }
        #expect(store.state.storeCreditCatalog.errorMessage == error.message)
        await store.finish()
    }

    @Test("広告主は地図の管理操作から広告主ダッシュボードを開く")
    @MainActor
    func advertiserMapActionOpensAdvertiserDashboard() async {
        let appState = Shared<AppState?>(value: AppStateFixture.state())
        let role = UserRole.advertiser("owner")
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(role) }
        initial.map = initial.makeMapState(userRole: role)
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.map(.delegate(.settingsOrAdminTapped)))

        #expect(store.state.destination?.advertiserDashboard?.userRole == role)
        await store.finish()
    }

    @Test("広告主認証の成功をDashboardへ反映し、guest応答は拒否する")
    @MainActor
    func advertiserAuthenticationUpdatesOnlyAdvertiserSessions() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        let advertiser = UserRole.advertiser("owner")
        let sponsorship = SponsorshipUsecaseSpy()
        var settings = withDependencies {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
        } operation: {
            SettingsFeature.State(
                selection: SceneSelection(festivalId: fixture.festival.id, districtId: nil),
                festivals: [fixture.festival], userRole: .guest, appState: appState
            )
        }
        settings.destination = .advertiserAuth(AdvertiserAuthFeature.State())
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(.guest) }
        initial.map = initial.makeMapState(userRole: .guest)
        initial.destination = .settings(settings)
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[SponsorshipUsecaseKey.self] = sponsorship
        }
        store.exhaustivity = .off

        await store.send(
            .destination(
                .presented(
                    .settings(
                        .destination(
                            .presented(
                                .advertiserAuth(.received(.success(advertiser)))
                            ))))))
        #expect(store.state.launchState == .festival(advertiser))
        #expect(store.state.destination?.advertiserDashboard?.userRole == advertiser)

        var guestSettings = withDependencies {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
        } operation: {
            SettingsFeature.State(
                selection: SceneSelection(festivalId: fixture.festival.id, districtId: nil),
                festivals: [fixture.festival], userRole: .guest, appState: appState
            )
        }
        guestSettings.destination = .advertiserAuth(AdvertiserAuthFeature.State())
        var guestInitial = RootFeature.State(appState: appState)
        guestInitial.destination = .settings(guestSettings)
        let guestStore = TestStore(initialState: guestInitial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        guestStore.exhaustivity = .off

        await guestStore.send(
            .destination(
                .presented(
                    .settings(
                        .destination(
                            .presented(
                                .advertiserAuth(.received(.success(.guest)))
                            ))))))
        #expect(guestStore.state.alert == .error("広告主としてログインできませんでした"))
        #expect(guestStore.state.destination?.settings != nil)
        let emailBinding = AdvertiserAuthFeature.Action.binding(.set(\.email, "owner@example.com"))
        let authSettingsAction = SettingsFeature.Action.destination(.presented(.advertiserAuth(emailBinding)))
        await guestStore.send(.destination(.presented(.settings(authSettingsAction))))
        #expect(guestStore.state.destination?.settings?.destination?.advertiserAuth?.email == "owner@example.com")
        await store.finish()
        await guestStore.finish()
    }

    @Test("町を選択中に広告主認証が成功したら町画面を維持する")
    @MainActor
    func advertiserSignInPreservesSelectedDistrict() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: AppStateFixture.state())
        let role = UserRole.advertiser("owner")
        var settings = withDependencies {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
        } operation: {
            SettingsFeature.State(
                selection: SceneSelection(festivalId: fixture.festival.id, districtId: nil),
                festivals: [fixture.festival], userRole: .guest, appState: appState
            )
        }
        settings.destination = .advertiserAuth(AdvertiserAuthFeature.State())
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(.guest) }
        initial.map = initial.makeMapState(userRole: .guest)
        initial.destination = .settings(settings)
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        let authResult = AdvertiserAuthFeature.Action.received(.success(role))
        let authSettingsAction = SettingsFeature.Action.destination(.presented(.advertiserAuth(authResult)))
        await store.send(.destination(.presented(.settings(authSettingsAction))))

        #expect(store.state.launchState == .district(role, nil))
        #expect(store.state.map?.userRole == role)
        #expect(store.state.destination?.advertiserDashboard?.userRole == role)
        await store.finish()
    }

    @Test("存在する町を指定した場合は地図の町経路を選択する")
    @MainActor
    func routeTapSelectsExistingDistrict() async {
        let fixture = RootFeatureFixture()
        var initial = RootFeature.State(appState: Shared(value: fixture.appState))
        initial.map = initial.makeMapState(userRole: .guest)
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[LoadDistrictStateUseCaseKey.self] = DistrictLoadSpy(
                response: LaunchDistrictPack(
                    editionId: nil,
                    performances: [], routes: [], points: [], passages: [], currentRouteId: nil
                ))
        }
        store.exhaustivity = .off

        await store.send(.routeTapped(fixture.district.id))
        await store.receive(.map(.contentSelected(.route(fixture.district))))
        #expect(store.state.sheet == nil)
        await store.finish()
    }

    @Test("未処理のDestination通知はRoot状態を変更しない")
    @MainActor
    func emptyDestinationActionIsIgnored() async {
        let dashboard = AdvertiserDashboardFeature.State(
            userRole: .advertiser("owner"), appState: Shared(value: nil)
        )
        var initial = RootFeature.State()
        initial.destination = .advertiserDashboard(dashboard)
        var expectedDashboard = dashboard
        expectedDashboard.destination = .changePassword(ChangePasswordFeature.State())
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }

        await store.send(.destination(.presented(.advertiserDashboard(.changePasswordTapped)))) {
            $0.destination = .advertiserDashboard(expectedDashboard)
        }
        await store.finish()
    }

    @Test("ゲスト権限では管理画面の遷移先を構築できない")
    @MainActor
    func guestRoleCannotCreateAdminDestination() {
        let fixture = RootFeatureFixture()
        for role in [UserRole.guest, .advertiser("owner-1")] {
            var state = RootFeature.State(appState: Shared<AppState?>(value: fixture.appState))
            let changed = RootFeature().setAdminDestination(state: &state, userRole: role)

            #expect(!changed)
            #expect(state.destination == nil)
            #expect(state.alert == nil)
        }
    }

    @Test("起動結果が未設定ユーザーなら地図を作らずOnboardingの祭典一覧を一度取得する")
    @MainActor
    func onboardingLaunchLoadsFestivalOptions() async {
        let fixture = RootFeatureFixture()
        let store = TestStore(
            initialState: RootFeature.State(
                appState: Shared<AppState?>(value: fixture.appState)
            )
        ) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[FetchFestivalListUseCaseKey.self] = FetchFestivalListUseCaseSpy(
                festivals: [fixture.festival]
            )
        }
        store.exhaustivity = .off

        await store.send(.launchFinished(.onboarding, nil))
        await store.receive(.onboarding(.onAppear))
        await store.receive(.onboarding(.festivalsLoaded(.success([fixture.festival]))))
        #expect(store.state.map == nil)
        #expect(store.state.destination == nil)
        #expect(store.state.onboarding?.festivals == [fixture.festival])
        await store.finish()
    }

    @Test("設定画面で町の経路を選ぶと管理権限と経路を保持して地図を更新する")
    @MainActor
    func selectingDistrictRouteUpdatesMapWithoutDroppingSelection() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: AppStateFixture.state())
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(.guest) }
        initial.map = initial.makeMapState(userRole: .guest)
        initial.destination = .settings(
            withDependencies {
                $0.installTestSpies()
                $0.values = rootTestConstantValues()
            } operation: {
                SettingsFeature.State(
                    selection: .init(festivalId: fixture.festival.id, districtId: nil),
                    festivals: [fixture.festival],
                    userRole: .guest,
                    appState: appState
                )
            })
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
        }
        store.exhaustivity = .off

        let role = UserRole.district(fixture.district.id)
        await store.send(
            .destination(
                .presented(
                    .settings(
                        .delegate(.sceneSelectionChanged(role, "route"))
                    ))))
        #expect(store.state.launchState == .district(role, "route"))
        #expect(store.state.map?.userRole == role)
        #expect(store.state.map?.selectedContent == .route(fixture.district))
        await store.finish()
    }

    @Test("祭典の管理画面からログアウトして町を選択した状態に戻る場合も経路を保持する")
    @MainActor
    func signOutRestoresDistrictRouteSelection() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: AppStateFixture.state())
        let role = UserRole.headquarter(fixture.festival.id)
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(role) }
        initial.map = initial.makeMapState(userRole: role)
        initial.destination = .adminFestival(.init(fixture.festival, appState: appState))
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(
            .destination(
                .presented(
                    .adminFestival(
                        .signOutReceived(.success(.district(.guest, "route")))
                    ))))
        #expect(store.state.launchState == .district(.guest, "route"))
        #expect(store.state.map?.selectedContent == .route(fixture.district))
        #expect(store.state.map?.userRole == .guest)
        #expect(store.state.destination == nil)
        await store.finish()
    }

    @Test("Root直下の設定画面からのログアウト結果をRootへ反映する")
    @MainActor
    func signOutFromRootSettingsClearsNavigation() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        let role = UserRole.headquarter(fixture.festival.id)
        let settings = withDependencies {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
        } operation: {
            SettingsFeature.State(
                selection: SceneSelection(festivalId: fixture.festival.id, districtId: nil),
                festivals: [fixture.festival], userRole: role, appState: appState
            )
        }
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(role) }
        initial.map = initial.makeMapState(userRole: role)
        initial.destination = .settings(settings)
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(
            .destination(
                .presented(
                    .settings(
                        .signOutReceived(.success(.festival(.guest)))
                    ))))

        #expect(store.state.launchState == .festival(.guest))
        #expect(store.state.map?.userRole == .guest)
        #expect(store.state.destination == nil)
        await store.finish()
    }

    @Test("管理画面内の設定からのログアウト結果をRootへ反映する")
    @MainActor
    func signOutFromFestivalSettingsClearsNavigation() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        let role = UserRole.headquarter(fixture.festival.id)
        let settings = withDependencies {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
        } operation: {
            SettingsFeature.State(
                selection: SceneSelection(festivalId: fixture.festival.id, districtId: nil),
                festivals: [fixture.festival], userRole: role, appState: appState
            )
        }
        var dashboard = FestivalDashboardFeature.State(fixture.festival, appState: appState)
        dashboard.destination = .settings(settings)
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(role) }
        initial.map = initial.makeMapState(userRole: role)
        initial.destination = .adminFestival(dashboard)
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(
            .destination(
                .presented(
                    .adminFestival(
                        .destination(
                            .presented(
                                .settings(.signOutReceived(.success(.festival(.guest))))
                            ))))))

        #expect(store.state.launchState == .festival(.guest))
        #expect(store.state.map?.userRole == .guest)
        #expect(store.state.destination == nil)
        await store.finish()
    }

    @Test("Rootの設定画面でライセンスを開いても親の管理先と地図は切り替えない")
    @MainActor
    func licenseNavigationRemainsInSettingsChild() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(.guest) }
        initial.map = initial.makeMapState(userRole: .guest)
        initial.destination = .settings(
            withDependencies {
                $0.installTestSpies()
                $0.values = rootTestConstantValues()
            } operation: {
                SettingsFeature.State(
                    selection: SceneSelection(festivalId: fixture.festival.id, districtId: nil),
                    festivals: [fixture.festival],
                    userRole: .guest,
                    appState: appState
                )
            })
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
        }
        store.exhaustivity = .off

        await store.send(.destination(.presented(.settings(.licenseTapped))))
        #expect(store.state.destination?.settings?.navigationDestination == .license)
        #expect(store.state.map?.userRole == .guest)
        await store.finish()
    }

    @Test("Onboardingで祭典一覧の読み込みに失敗した場合はRootをエラー画面へ切り替えない")
    @MainActor
    func onboardingFetchFailureStaysInsideChildWithoutLosingScene() async {
        var initial = RootFeature.State()
        initial.$launchState.withLock { $0 = .onboarding }
        initial.onboarding = initial.makeOnboardingState()
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        let error = AppError.be(.network("offline"))
        await store.send(.onboarding(.festivalsLoaded(.failure(error))))
        #expect(store.state.scene == .onboarding)
        #expect(store.state.onboarding?.festivalErrorMessaage == error.message)
        #expect(store.state.map == nil)
        await store.finish()
    }

    @Test("経路地図の屋台配信位置から町紹介を開くと配信時刻を紹介画面へ引き継ぐ")
    @MainActor
    func routeMapAnnotationOpensDistrictIntroduction() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: AppStateFixture.state())
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .district(.guest, nil) }
        initial.map = PublicMapFeature.State(
            festival: fixture.festival,
            district: fixture.district,
            routeId: nil,
            userRole: .guest,
            appState: appState
        )
        let pack = DistrictPack(district: fixture.district, performances: [])
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[FetchDistrictUseCaseKey.self] = FetchDistrictUseCaseSpy(pack: pack)
            $0[ImageCacheClientKey.self] = ImageCacheClientSpy()
        }
        store.exhaustivity = .off

        let entry = FloatEntry(
            floatLocation: FloatLocation(
                id: "route-float",
                districtId: fixture.district.id,
                coordinate: Coordinate(latitude: 35.1, longitude: 139.1)
            ),
            district: fixture.district
        )
        #expect(store.state.map?.destination?.route != nil)
        await store.send(.map(.destination(.presented(.route(.locationTapped(entry))))))
        await store.receive(
            .introductionPrepared(
                .success(
                    .district(
                        fixture.festival, pack, entry.floatLocation.timestamp
                    ))))
        #expect(store.state.sheet?.district != nil)
        #expect(store.state.map?.selectedContent == .route(fixture.district))
        await store.finish()
    }

    @Test("本部管理画面の町一覧遷移はRootの画面スタックを置き換えず子画面だけを開く")
    @MainActor
    func adminChildNavigationDoesNotReplaceRootDestination() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        let role = UserRole.headquarter(fixture.festival.id)
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(role) }
        initial.map = initial.makeMapState(userRole: role)
        initial.destination = .adminFestival(.init(fixture.festival, appState: appState))
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.destination(.presented(.adminFestival(.districtsTapped))))
        #expect(store.state.destination?.adminFestival?.destination?.districts != nil)
        #expect(store.state.launchState == .festival(role))
        #expect(store.state.map != nil)
        await store.finish()
    }

    @Test("最初のlaunchだけがUseCaseを呼び、取得したゲストシーンへ遷移する")
    @MainActor
    func firstLaunchFetchesSceneExactlyOnce() async {
        let fixture = RootFeatureFixture()
        let launchSpy = RootLaunchSuccessSpy(result: .festival(.guest))
        let store = TestStore(
            initialState: RootFeature.State(
                appState: Shared<AppState?>(value: fixture.appState)
            )
        ) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[LaunchSceneUseCaseKey.self] = launchSpy
        }
        store.exhaustivity = .off

        await store.send(.launch)
        #expect(store.state.didLaunch)
        await store.receive(.launchFinished(.festival(.guest), nil))
        #expect(store.state.map != nil)
        #expect(store.state.launchState == .festival(.guest))
        await store.send(.launch)
        #expect(await launchSpy.calls == 1)
        await store.finish()
    }

    @Test("未ログイン時に地図のgearshapeから設定を開く")
    @MainActor
    func guestGearOpensSettings() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        var initialState = RootFeature.State(appState: appState)
        initialState.$launchState.withLock { $0 = .festival(.guest) }
        initialState.map = PublicMapFeature.State(
            festival: fixture.festival,
            userRole: .guest,
            appState: appState
        )
        let selection = SceneSelection(festivalId: fixture.festival.id, districtId: nil)
        let store = TestStore(initialState: initialState) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
            $0[FetchFestivalListUseCaseKey.self] = FetchFestivalListUseCaseSpy(festivals: [fixture.festival])
            $0[GetSceneSelectionUseCaseKey.self] = GetSceneSelectionUseCaseSpy(selection: selection)
        }
        store.exhaustivity = .off

        await store.send(.map(.delegate(.settingsOrAdminTapped)))
        await store.receive(
            .settingsPrepared(
                .success(
                    SettingsPreparation(
                        festivals: [fixture.festival],
                        selection: selection
                    ))))

        #expect(store.state.destination?.settings != nil)
        await store.finish()
    }

    @Test("ログイン済みの地図から管理画面を開く")
    @MainActor
    func authenticatedGearOpensAdmin() async {
        let fixture = RootFeatureFixture()
        let role = UserRole.headquarter(fixture.festival.id)
        let appState = Shared<AppState?>(value: fixture.appState)
        var initialState = RootFeature.State(appState: appState)
        initialState.$launchState.withLock { $0 = .festival(role) }
        initialState.map = initialState.makeMapState(userRole: role)
        let store = TestStore(initialState: initialState) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.map(.delegate(.settingsOrAdminTapped)))

        #expect(store.state.destination?.adminFestival != nil)
        await store.finish()
    }

    @Test("ログイン成功時に設定を管理画面へ置き換える")
    @MainActor
    func loginReplacesSettingsWithAdminDestination() async {
        let fixture = RootFeatureFixture()
        let role = UserRole.headquarter(fixture.festival.id)
        let appState = Shared<AppState?>(value: fixture.appState)
        var initialState = RootFeature.State(appState: appState)
        initialState.$launchState.withLock { $0 = .festival(.guest) }
        initialState.map = initialState.makeMapState(userRole: .guest)
        var settingsState = withDependencies {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
        } operation: {
            SettingsFeature.State(
                selection: SceneSelection(festivalId: fixture.festival.id, districtId: nil),
                festivals: [fixture.festival],
                userRole: .guest,
                appState: appState
            )
        }
        settingsState.destination = .login(LoginFeature.State(appState: appState))
        initialState.destination = .settings(settingsState)
        let store = TestStore(initialState: initialState) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
        }
        store.exhaustivity = .off

        await store.send(
            .destination(
                .presented(
                    .settings(
                        .destination(.presented(.login(.received(.success(.signedIn(role))))))
                    ))))

        #expect(store.state.launchState == .festival(role))
        #expect(store.state.map?.userRole == role)
        #expect(store.state.destination?.settings == nil)
        #expect(store.state.destination?.adminFestival != nil)
        await store.finish()
    }

    @Test("町管理者としてログインした場合は地区IDを維持し地図と管理画面を更新する")
    @MainActor
    func districtLoginActivatesCorrespondingAdminDashboard() async {
        let fixture = RootFeatureFixture()
        let role = UserRole.district(fixture.district.id)
        let appState = Shared<AppState?>(value: fixture.appState)
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(.guest) }
        initial.map = initial.makeMapState(userRole: .guest)
        var settings = withDependencies {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
        } operation: {
            SettingsFeature.State(
                selection: .init(festivalId: fixture.festival.id, districtId: nil),
                festivals: [fixture.festival],
                userRole: .guest,
                appState: appState
            )
        }
        settings.destination = .login(LoginFeature.State(appState: appState))
        initial.destination = .settings(settings)
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
        }
        store.exhaustivity = .off

        await store.send(
            .destination(
                .presented(
                    .settings(
                        .destination(.presented(.login(.received(.success(.signedIn(role))))))
                    ))))
        #expect(store.state.launchState == .district(role, nil))
        #expect(store.state.map?.userRole == role)
        #expect(store.state.destination?.adminDistrict != nil)
        await store.finish()
    }

    @Test("ゲスト権限を管理者ログイン成功として受け取っても管理画面への昇格を拒否する")
    @MainActor
    func guestLoginResponseCannotActivateAdminDashboard() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(.guest) }
        initial.map = initial.makeMapState(userRole: .guest)
        var settings = withDependencies {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
        } operation: {
            SettingsFeature.State(
                selection: .init(festivalId: fixture.festival.id, districtId: nil),
                festivals: [fixture.festival],
                userRole: .guest,
                appState: appState
            )
        }
        settings.destination = .login(LoginFeature.State(appState: appState))
        initial.destination = .settings(settings)
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
        }
        store.exhaustivity = .off

        await store.send(
            .destination(
                .presented(
                    .settings(
                        .destination(.presented(.login(.received(.success(.signedIn(.guest))))))
                    ))))
        #expect(store.state.launchState == .festival(.guest))
        #expect(store.state.destination?.adminDistrict == nil)
        #expect(store.state.destination?.adminFestival == nil)
        #expect(store.state.alert == .error("管理者としてログインできませんでした"))
        await store.finish()
    }

    @Test("ログアウト後は管理画面を破棄して地図へ戻る")
    @MainActor
    func signOutClearsAdminDestination() async {
        let fixture = RootFeatureFixture()
        let role = UserRole.headquarter(fixture.festival.id)
        let appState = Shared<AppState?>(value: fixture.appState)
        var initialState = RootFeature.State(appState: appState)
        initialState.$launchState.withLock { $0 = .festival(role) }
        initialState.map = initialState.makeMapState(userRole: role)
        initialState.destination = .adminFestival(.init(fixture.festival, appState: appState))
        let store = TestStore(initialState: initialState) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.destination(.presented(.adminFestival(.signOutReceived(.success(.festival(.guest)))))))

        #expect(store.state.launchState == .festival(.guest))
        #expect(store.state.map?.userRole == .guest)
        #expect(store.state.destination == nil)
        await store.finish()
    }

    @Test("以前に管理画面を選択していても祭典シーンの起動は地図を表示する")
    @MainActor
    func festivalLaunchIgnoresLegacyAdminSelection() async throws {
        let fixture = RootFeatureFixture()
        let role = UserRole.headquarter(fixture.festival.id)
        let suiteName = "MaToolUnitTest-" + UUID().uuidString
        let defaults = try makeUserDefaultsTestSuite(named: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("admin", forKey: "lastMainScreen")
        let initialState = RootFeature.State(appState: Shared(value: Optional(fixture.appState)))
        let store = TestStore(initialState: initialState) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[UserDefaltsManagerKey.self] = UserDefaltsManager(defaults: defaults)
        }
        store.exhaustivity = .off

        await store.send(.launchFinished(.festival(role), nil))

        #expect(store.state.map != nil)
        #expect(store.state.destination == nil)
        await store.finish()
    }

    @Test("ゲストの祭典シーン起動は地図を表示し管理画面へ遷移しない")
    @MainActor
    func guestFestivalLaunchDisplaysMap() async {
        let fixture = RootFeatureFixture()
        let initialState = RootFeature.State(appState: Shared(value: Optional(fixture.appState)))
        let store = TestStore(initialState: initialState) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.launchFinished(.festival(.guest), nil))

        #expect(store.state.map != nil)
        #expect(store.state.destination == nil)
        await store.finish()
    }

    @Test("以前に管理画面を選択していても地区シーンの起動は地図を表示する")
    @MainActor
    func districtLaunchIgnoresLegacyAdminSelection() async throws {
        let fixture = RootFeatureFixture()
        let role = UserRole.district(fixture.district.id)
        let appState = Shared<AppState?>(value: fixture.appState)
        let suiteName = "MaToolUnitTest-" + UUID().uuidString
        let defaults = try makeUserDefaultsTestSuite(named: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("admin", forKey: "lastMainScreen")
        let store = TestStore(initialState: RootFeature.State(appState: appState)) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[UserDefaltsManagerKey.self] = UserDefaltsManager(defaults: defaults)
        }
        store.exhaustivity = .off

        await store.send(.launchFinished(.district(role, nil), nil))
        #expect(store.state.launchState == .district(role, nil))
        #expect(store.state.map?.userRole == role)
        #expect(store.state.destination == nil)
        await store.finish()
    }

    @Test("紹介ボタンは対象画像の読み込み後に該当するSheet rootを表示する")
    @MainActor
    func introductionUsesSelectedMapContent() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        var initialState = RootFeature.State(appState: appState)
        initialState.$launchState.withLock { $0 = .festival(.guest) }
        initialState.map = initialState.makeMapState(userRole: .guest)
        let store = TestStore(initialState: initialState) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[ImageCacheClientKey.self] = ImageCacheClientSpy()
        }
        store.exhaustivity = .off

        await store.send(.map(.delegate(.introductionTapped))) {
            $0.isIntroductionLoading = true
        }
        await store.receive(.introductionPrepared(.success(.festival(fixture.festival)))) {
            $0.isIntroductionLoading = false
            $0.sheet = .festival(
                FestivalInfoFeature.State(
                    fixture.festival,
                    appState: appState
                ))
        }
        #expect(store.state.sheet?.festival != nil)

        await store.send(.sheet(.dismiss))
        #expect(store.state.sheet == nil)
        #expect(store.state.map?.selectedContent == .locations)
        await store.finish()

        let routeAppState = Shared<AppState?>(value: fixture.appState)
        var routeInitialState = RootFeature.State(appState: routeAppState)
        routeInitialState.$launchState.withLock { $0 = .district(.guest, nil) }
        routeInitialState.map = PublicMapFeature.State(
            festival: fixture.festival,
            district: fixture.district,
            routeId: nil,
            userRole: .guest,
            appState: routeAppState
        )
        let routeStore = TestStore(initialState: routeInitialState) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[FetchDistrictUseCaseKey.self] = FetchDistrictUseCaseSpy(
                pack: DistrictPack(district: fixture.district, performances: [])
            )
            $0[ImageCacheClientKey.self] = ImageCacheClientSpy()
        }
        routeStore.exhaustivity = .off

        let pack = DistrictPack(district: fixture.district, performances: [])
        await routeStore.send(.map(.delegate(.introductionTapped))) {
            $0.isIntroductionLoading = true
        }
        await routeStore.receive(.introductionPrepared(.success(.district(fixture.festival, pack, nil)))) {
            $0.isIntroductionLoading = false
            $0.sheet = .district(
                DistrictIntroductionRootFeature.State(
                    pack,
                    festival: fixture.festival,
                    appState: routeAppState
                ))
        }
        #expect(routeStore.state.sheet?.district != nil)
        #expect(routeStore.state.sheet?.festival == nil)
        await routeStore.finish()
    }

    @Test("屋台アノテーションから対応する町の紹介を開く")
    @MainActor
    func floatAnnotationOpensDistrictIntroduction() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        var initialState = RootFeature.State(appState: appState)
        initialState.$launchState.withLock { $0 = .festival(.guest) }
        initialState.map = initialState.makeMapState(userRole: .guest)
        let store = TestStore(initialState: initialState) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[FetchDistrictUseCaseKey.self] = FetchDistrictUseCaseSpy(
                pack: DistrictPack(district: fixture.district, performances: [])
            )
            $0[ImageCacheClientKey.self] = ImageCacheClientSpy()
        }
        store.exhaustivity = .off

        let entry = FloatEntry(
            floatLocation: FloatLocation(
                id: "float",
                districtId: fixture.district.id,
                coordinate: Coordinate(latitude: 35, longitude: 139)
            ),
            district: fixture.district
        )
        let pack = DistrictPack(district: fixture.district, performances: [])
        await store.send(.map(.destination(.presented(.locations(.floatTapped(entry)))))) {
            $0.isIntroductionLoading = true
        }
        await store.receive(
            .introductionPrepared(
                .success(
                    .district(
                        fixture.festival, pack, entry.floatLocation.timestamp
                    )))
        ) {
            $0.isIntroductionLoading = false
            $0.sheet = .district(
                DistrictIntroductionRootFeature.State(
                    pack,
                    festival: fixture.festival,
                    locationTimestamp: entry.floatLocation.timestamp,
                    appState: appState
                ))
        }

        #expect(store.state.sheet?.district != nil)
        #expect(store.state.map?.selectedContent == .locations)
        await store.finish()
    }

    @Test("地図上の配信位置から町紹介を開く際に地区取得が失敗したら取得理由を提示する")
    @MainActor
    func annotationIntroductionFailureReportsFetchError() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(.guest) }
        initial.map = initial.makeMapState(userRole: .guest)
        let error = AppError.be(.network("district unavailable"))
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[FetchDistrictUseCaseKey.self] = RootDistrictFetchFailureSpy(error: error)
        }
        store.exhaustivity = .off
        let entry = FloatEntry(
            floatLocation: FloatLocation(
                id: "float-1", districtId: fixture.district.id,
                coordinate: Coordinate(latitude: 35, longitude: 139)
            ),
            district: fixture.district
        )

        await store.send(.map(.destination(.presented(.locations(.floatTapped(entry)))))) {
            $0.isIntroductionLoading = true
        }
        await store.receive(.introductionPrepared(.failure(error))) {
            $0.isIntroductionLoading = false
            $0.alert = .error(error.message)
        }
        #expect(store.state.sheet == nil)
        await store.finish()
    }

    @Test("設定準備に失敗した後は読み込みを終了して再試行できる")
    @MainActor
    func retriesSettingsPreparationAfterFailure() async {
        let useCase = FailingFestivalListUseCaseSpy()
        let error = AppError.be(.network("network"))
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        var initialState = RootFeature.State(appState: appState)
        initialState.$launchState.withLock { $0 = .festival(.guest) }
        initialState.map = PublicMapFeature.State(
            festival: fixture.festival,
            userRole: .guest,
            appState: appState
        )
        let store = TestStore(initialState: initialState) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
            $0[FetchFestivalListUseCaseKey.self] = useCase
        }

        await store.send(.map(.delegate(.settingsOrAdminTapped))) {
            $0.isDestinationLoading = true
        }
        await store.receive(.settingsPrepared(.failure(error))) {
            $0.isDestinationLoading = false
            $0.alert = AlertFeature.error("設定画面の準備に失敗しました。\n\(error.message)")
        }

        await store.send(.alert(.presented(.okTapped))) {
            $0.alert = nil
        }
        await store.send(.map(.delegate(.settingsOrAdminTapped))) {
            $0.isDestinationLoading = true
        }
        await store.receive(.settingsPrepared(.failure(error))) {
            $0.isDestinationLoading = false
            $0.alert = AlertFeature.error("設定画面の準備に失敗しました。\n\(error.message)")
        }

        #expect(await useCase.fetchCallCount() == 2)
    }
    @Test("起動状態は地図・オンボーディング・エラー表示へ漏れなく変換される")
    func sceneIsDerivedFromLaunchState() {
        var state = RootFeature.State()
        #expect(state.scene == .loading)

        state.$launchState.withLock { $0 = .onboarding }
        #expect(state.scene == .onboarding)

        state.$launchState.withLock { $0 = .festival(.guest) }
        #expect(state.scene == .map)

        state.$launchState.withLock { $0 = .district(.district("district"), "route") }
        #expect(state.scene == .map)

        state.$launchState.withLock { $0 = .festival(.headquarter("festival")) }
        #expect(state.scene == .map)

        state.$launchState.withLock { $0 = .error("offline") }
        #expect(state.scene == .error("offline"))
    }

    @Test("AppStateが無いと地図を作らず、町がある場合は町選択を引き継ぐ")
    func mapStateRespectsAvailableAppState() {
        let empty = RootFeature.State()
        #expect(empty.makeMapState(userRole: .guest) == nil)

        let appState = Shared<AppState?>(value: AppStateFixture.state())
        let state = RootFeature.State(appState: appState)
        let map = state.makeMapState(userRole: .district("district"), currentRouteId: "route")

        #expect(map != nil)
        #expect(map?.selectedContent == .route(AppStateFixture.district()))
        #expect(map?.userRole == .district("district"))
    }

    @Test("オンボーディングの状態は起動状態とアプリ情報を共有する")
    func onboardingStateSharesLaunchState() {
        let appState = Shared<AppState?>(value: nil)
        var state = RootFeature.State(appState: appState)
        let onboarding = state.makeOnboardingState()

        #expect(onboarding.launchState == .loading)
        state.$launchState.withLock { $0 = .onboarding }
        #expect(onboarding.launchState == .onboarding)
    }

    @Test("起動状態がエラーの場合だけ障害情報をエラー領域に表示する")
    func statusIsClassifiedByLaunchScene() {
        var state = RootFeature.State()
        let status = StatusCheckResult.updateRequired(
            storeURL: URL(string: "https://apps.apple.com/app/id123")!
        )
        state.status = status
        #expect(state.errorStatus == nil)
        #expect(state.normalStatus == status)

        state.$launchState.withLock { $0 = .error("offline") }
        #expect(state.errorStatus == status)
        #expect(state.normalStatus == nil)
        state.$launchState.withLock { $0 = .onboarding }
        #expect(state.errorStatus == nil)
        #expect(state.normalStatus == status)
    }

    @Test("メンテナンス情報のDismissは起動状態と地図を変更しない")
    @MainActor
    func dismissStatusOnlyClearsStatus() async {
        let fixture = RootFeatureFixture()
        var state = RootFeature.State(appState: Shared<AppState?>(value: fixture.appState))
        state.$launchState.withLock { $0 = .festival(.guest) }
        state.map = state.makeMapState(userRole: .guest)
        state.status = .maintenance(message: "maintenance", until: Date(timeIntervalSince1970: 2_000_000_000))
        let store = TestStore(initialState: state) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }

        await store.send(.statusDismissed) {
            $0.status = nil
        }
        #expect(store.state.launchState == .festival(.guest))
        #expect(store.state.map != nil)
        await store.finish()
    }

    @Test("紹介データの取得失敗後は読み込みを解除してエラー原因を表示する")
    @MainActor
    func failedIntroductionShowsMessage() async {
        let error = AppError.be(.network("offline"))
        var state = RootFeature.State()
        state.isIntroductionLoading = true
        let store = TestStore(initialState: state) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }

        await store.send(.introductionPrepared(.failure(error))) {
            $0.isIntroductionLoading = false
            $0.alert = AlertFeature.error(error.message)
        }
        #expect(store.state.sheet == nil)
        await store.finish()
    }

    @Test("設定準備が成功しても起動シーンが確定していなければ設定画面を表示しない")
    @MainActor
    func settingsResultIgnoredBeforeLaunchFinishes() async {
        var state = RootFeature.State()
        state.isDestinationLoading = true
        let store = TestStore(initialState: state) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }

        await store.send(
            .settingsPrepared(
                .success(
                    .init(
                        festivals: [AppStateFixture.festival()],
                        selection: SceneSelection(festivalId: "festival", districtId: nil)
                    )))
        ) {
            $0.isDestinationLoading = false
        }
        #expect(store.state.destination == nil)
        await store.finish()
    }

    @Test("緊急ログアウト失敗時は管理画面を残し失敗理由を警告する")
    @MainActor
    func failedEmergencySignOutKeepsCurrentScene() async {
        let fixture = RootFeatureFixture()
        var state = RootFeature.State(appState: Shared<AppState?>(value: fixture.appState))
        state.$launchState.withLock { $0 = .festival(.headquarter("festival")) }
        state.map = state.makeMapState(userRole: .headquarter("festival"))
        state.isEmergencySignOutLoading = true
        let store = TestStore(initialState: state) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        let error = AppError.be(.network("offline"))

        await store.send(.emergencySignOutReceived(.failure(error))) {
            $0.isEmergencySignOutLoading = false
            $0.alert = AlertFeature.error("ログアウトに失敗しました。 \(error.message)")
        }
        #expect(store.state.launchState == .festival(.headquarter("festival")))
        await store.finish()
    }

    @Test("緊急ログアウト成功時は管理者の画面状態を破棄する")
    @MainActor
    func successfulEmergencySignOutResetsAdminScene() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        var state = RootFeature.State(appState: appState)
        state.$launchState.withLock { $0 = .festival(.headquarter("festival")) }
        state.map = state.makeMapState(userRole: .headquarter("festival"))
        state.destination = .adminFestival(.init(fixture.festival, appState: appState))
        state.isEmergencySignOutLoading = true
        let store = TestStore(initialState: state) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.emergencySignOutReceived(.success(.onboarding)))
        #expect(store.state.launchState == .onboarding)
        #expect(store.state.map == nil)
        #expect(store.state.destination == nil)
        #expect(store.state.onboarding != nil)
        #expect(!store.state.isEmergencySignOutLoading)
        await store.finish()
    }

    @Test("起動に失敗したときは中途半端な地図やオンボーディング状態を保持しない")
    @MainActor
    func launchFailureClearsDestinations() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        var state = RootFeature.State(appState: appState)
        state.map = state.makeMapState(userRole: .guest)
        let store = TestStore(initialState: state) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.launchFinished(.error("offline"), nil))
        #expect(store.state.scene == .error("offline"))
        #expect(store.state.map == nil)
        #expect(store.state.onboarding == nil)
        #expect(store.state.destination == nil)
        await store.finish()
    }

    @Test("町シーンのゲスト起動は地図を表示する")
    @MainActor
    func districtGuestLaunchRestoresMapWithoutAdmin() async {
        let fixture = RootFeatureFixture()
        let store = TestStore(
            initialState: RootFeature.State(appState: Shared<AppState?>(value: fixture.appState))
        ) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.launchFinished(.district(.guest, nil), nil))
        #expect(store.state.launchState == .district(.guest, nil))
        #expect(store.state.map != nil)
        #expect(store.state.destination == nil)
        await store.finish()
    }

    @Test("他の祭典の本部権限では操作から管理画面を開けない")
    @MainActor
    func mismatchedAdminFestivalCannotOpenDashboard() async {
        let fixture = RootFeatureFixture()
        let role = UserRole.headquarter("different-festival")
        let store = TestStore(
            initialState: RootFeature.State(appState: Shared<AppState?>(value: fixture.appState))
        ) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.launchFinished(.festival(role), nil))
        await store.send(.map(.delegate(.settingsOrAdminTapped)))
        #expect(store.state.map?.userRole == role)
        #expect(store.state.destination == nil)
        #expect(store.state.alert == .error("情報の取得に失敗しました"))
        await store.finish()
    }

    @Test("起動待ち状態への緊急ログアウトでは以前の管理セッションをすべて破棄する")
    @MainActor
    func emergencySignOutToLoadingClearsSession() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(.headquarter(fixture.festival.id)) }
        initial.map = initial.makeMapState(userRole: .headquarter(fixture.festival.id))
        initial.destination = .adminFestival(.init(fixture.festival, appState: appState))
        initial.isEmergencySignOutLoading = true
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.emergencySignOutReceived(.success(.loading)))
        #expect(store.state.launchState == .loading)
        #expect(store.state.map == nil)
        #expect(store.state.onboarding == nil)
        #expect(store.state.destination == nil)
        #expect(!store.state.isEmergencySignOutLoading)
        await store.finish()
    }

    @Test("管理画面を閉じると地図へ戻る")
    @MainActor
    func dismissingAdminReturnsToMap() async {
        let fixture = RootFeatureFixture()
        let role = UserRole.headquarter(fixture.festival.id)
        let appState = Shared<AppState?>(value: fixture.appState)
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(role) }
        initial.map = initial.makeMapState(userRole: role)
        initial.destination = .adminFestival(.init(fixture.festival, appState: appState))
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.destination(.dismiss))
        #expect(store.state.destination == nil)
        #expect(store.state.map != nil)
        await store.finish()
    }

    @Test("緊急ログアウトの操作はUseCaseを一度呼び出し成功時にゲスト状態へ切り替える")
    @MainActor
    func emergencySignOutButtonInvokesUseCase() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        var initial = RootFeature.State(appState: appState)
        let role = UserRole.headquarter(fixture.festival.id)
        initial.$launchState.withLock { $0 = .festival(role) }
        initial.map = initial.makeMapState(userRole: role)
        let spy = RootSignOutSpy(result: .success(.festival(.guest)))
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[SignOutUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        await store.send(.map(.delegate(.emergencySignOutTapped)))
        await store.receive(.emergencySignOutReceived(.success(.festival(.guest))))
        #expect(await spy.calls == 1)
        #expect(store.state.launchState == .festival(.guest))
        #expect(!store.state.isEmergencySignOutLoading)
        await store.finish()
    }

    @Test("緊急ログアウト中の連打は二重にUseCaseを起動しない")
    @MainActor
    func repeatedEmergencySignOutWhileLoadingIsIgnored() async {
        let fixture = RootFeatureFixture()
        var initial = RootFeature.State(appState: Shared<AppState?>(value: fixture.appState))
        initial.$launchState.withLock { $0 = .festival(.guest) }
        initial.map = initial.makeMapState(userRole: .guest)
        initial.isEmergencySignOutLoading = true
        let spy = RootSignOutSpy(result: .success(.onboarding))
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[SignOutUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        await store.send(.map(.delegate(.emergencySignOutTapped)))
        #expect(await spy.calls == 0)
        #expect(store.state.isEmergencySignOutLoading)
        await store.finish()
    }

    @Test("現在地へ戻る操作は開いている紹介シートを閉じ地図の表示対象を現在地に戻す")
    @MainActor
    func currentLocationDismissesSheetAndSelectsLocations() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .district(.guest, nil) }
        initial.map = PublicMapFeature.State(
            festival: fixture.festival,
            district: fixture.district,
            routeId: nil,
            userRole: .guest,
            appState: appState
        )
        initial.sheet = .festival(.init(fixture.festival, appState: appState))
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.currentLocationTapped)
        await store.receive(.map(.contentSelected(.locations)))
        #expect(store.state.sheet == nil)
        #expect(store.state.map?.selectedContent == .locations)
        await store.finish()
    }

    @Test("設定画面の準備中は再タップしても二重の取得処理を開始しない")
    @MainActor
    func settingsTapWhileLoadingIsIgnored() async {
        let fixture = RootFeatureFixture()
        var initial = RootFeature.State(appState: Shared<AppState?>(value: fixture.appState))
        initial.$launchState.withLock { $0 = .festival(.guest) }
        initial.map = initial.makeMapState(userRole: .guest)
        initial.isDestinationLoading = true
        let spy = FailingFestivalListUseCaseSpy()
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[FetchFestivalListUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        await store.send(.map(.delegate(.settingsTapped)))
        #expect(await spy.fetchCallCount() == 0)
        #expect(store.state.isDestinationLoading)
        await store.finish()
    }

    @Test("紹介画面の準備中は同じ操作を繰り返しても取得を開始しない")
    @MainActor
    func introductionTapWhileLoadingIsIgnored() async {
        let fixture = RootFeatureFixture()
        var initial = RootFeature.State(appState: Shared<AppState?>(value: fixture.appState))
        initial.$launchState.withLock { $0 = .festival(.guest) }
        initial.map = initial.makeMapState(userRole: .guest)
        initial.isIntroductionLoading = true
        let spy = FetchDistrictUseCaseSpy()
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[FetchDistrictUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        await store.send(.map(.delegate(.introductionTapped)))
        #expect(await spy.requestedIDs.isEmpty)
        #expect(store.state.isIntroductionLoading)
        await store.finish()
    }

    @Test("設定画面で管理者からゲストへ切り替えると地図と設定画面を更新する")
    @MainActor
    func guestSceneSelectionClosesAdminDestination() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        let role = UserRole.headquarter(fixture.festival.id)
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(role) }
        initial.map = initial.makeMapState(userRole: role)
        initial.destination = .settings(
            withDependencies {
                $0.installTestSpies()
                $0.values = rootTestConstantValues()
            } operation: {
                SettingsFeature.State(
                    selection: .init(festivalId: fixture.festival.id, districtId: nil),
                    festivals: [fixture.festival],
                    userRole: role,
                    appState: appState
                )
            })
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
        }
        store.exhaustivity = .off

        await store.send(
            .destination(
                .presented(
                    .settings(
                        .delegate(.sceneSelectionChanged(.guest, nil))
                    ))))
        #expect(store.state.launchState == .festival(.guest))
        #expect(store.state.map?.userRole == .guest)
        #expect(store.state.destination == nil)
        await store.finish()
    }

    @Test("管理者の参加設定変更はゲスト地図と現在の設定画面を同時に作り直す")
    @MainActor
    func participationChangeRebuildsGuestSettings() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        let role = UserRole.headquarter(fixture.festival.id)
        let selection = SceneSelection(festivalId: fixture.festival.id, districtId: nil)
        let preparation = SettingsPreparation(
            festivals: [fixture.festival], selection: selection
        )
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(role) }
        initial.map = initial.makeMapState(userRole: role)
        initial.destination = .settings(
            withDependencies {
                $0.installTestSpies()
                $0.values = rootTestConstantValues()
            } operation: {
                SettingsFeature.State(
                    selection: selection, festivals: [fixture.festival],
                    userRole: role, appState: appState
                )
            })
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.values = rootTestConstantValues()
        }
        store.exhaustivity = .off

        await store.send(
            .destination(
                .presented(
                    .settings(
                        .delegate(.participationChanged(preparation))
                    ))))
        #expect(store.state.launchState == .festival(.guest))
        #expect(store.state.map?.userRole == .guest)
        #expect(store.state.destination?.settings?.userRole == .guest)
        await store.finish()
    }

    @Test("起動済みのRootへ再びlaunchが届いても起動UseCaseを重複実行しない")
    @MainActor
    func duplicateLaunchDoesNotCallBackend() async {
        var initial = RootFeature.State()
        initial.didLaunch = true
        let spy = LaunchSceneUseCaseSpy()
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[LaunchSceneUseCaseKey.self] = spy
        }
        await store.send(.launch)
        #expect(await spy.calls == 0)
        await store.finish()
    }

    @Test("ゲストとして続行するとOnboardingを閉じて祭典地図へ切り替える")
    @MainActor
    func guestOnboardingCompletionOpensMap() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(.guest) }
        initial.onboarding = initial.makeOnboardingState()
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.onboarding(.delegate(.continueAsGuest)))
        #expect(store.state.onboarding == nil)
        #expect(store.state.map?.userRole == .guest)
        #expect(store.state.scene == .map)
        await store.finish()
    }

    @Test("存在しない地区への経路切替要求は紹介シートを閉じ、地図側で選択だけ保持する")
    @MainActor
    func unknownDistrictRouteTapDoesNotStartLoad() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(.guest) }
        initial.map = initial.makeMapState(userRole: .guest)
        initial.sheet = .festival(
            FestivalInfoFeature.State(
                fixture.festival, appState: appState
            ))
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.routeTapped("unknown-district"))
        #expect(store.state.sheet == nil)
        #expect(store.state.map?.selectedContent == .locations)
        await store.finish()
    }

    @Test("権限に対応する町がない地区管理者は操作から管理画面を開けない")
    @MainActor
    func staleDistrictAdminRoleFallsBackToMap() async {
        let fixture = RootFeatureFixture()
        let store = TestStore(
            initialState: RootFeature.State(
                appState: Shared<AppState?>(value: fixture.appState)
            )
        ) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.launchFinished(.district(.district("deleted-district"), nil), nil))
        await store.send(.map(.delegate(.settingsOrAdminTapped)))
        #expect(store.state.map != nil)
        #expect(store.state.destination == nil)
        #expect(store.state.alert != nil)
        await store.finish()
    }

    @Test("Onboardingで町を選択すると指定ルートを保持して地区地図へ移行する")
    @MainActor
    func onboardingDistrictChoiceClosesOnboarding() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .district(.guest, nil) }
        initial.onboarding = initial.makeOnboardingState()
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.onboarding(.delegate(.districtSelected("selected-route"))))
        #expect(store.state.onboarding == nil)
        #expect(store.state.map?.userRole == .guest)
        #expect(store.state.scene == .map)
        await store.finish()
    }

}

private struct RootFeatureFixture {
    let festival: Festival
    let district: District
    let appState: AppState

    init() {
        festival = Festival(
            id: "festival",
            name: "Festival",
            subname: "Festival",
            base: Coordinate(latitude: 35, longitude: 139)
        )
        district = District(id: "district", name: "District", festivalId: festival.id)
        appState = AppState(
            festivalPack: LaunchFestivalPack(
                festival: festival,
                edition: Edition(id: "edition-2026", festivalId: festival.id, year: 2026),
                districts: [district],
                periods: [],
                locations: [],
                checkpoints: [],
                hazardSections: []
            ),
        )
    }

    @Test("地区管理者の画面でログアウトした時もRootが管理者状態を破棄する")
    @MainActor
    func districtAdminSignOutResetsNavigation() async {
        let fixture = RootFeatureFixture()
        let appState = Shared<AppState?>(value: fixture.appState)
        let role = UserRole.district(fixture.district.id)
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .district(role, nil) }
        initial.map = initial.makeMapState(userRole: role)
        initial.destination = .adminDistrict(.init(fixture.district, appState: appState))
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(
            .destination(
                .presented(
                    .adminDistrict(
                        .signOutReceived(.success(.festival(.guest)))
                    ))))
        #expect(store.state.launchState == .festival(.guest))
        #expect(store.state.map?.userRole == .guest)
        #expect(store.state.destination == nil)
        await store.finish()
    }

    @Test("エラー通知をスワイプで閉じた場合もRootの起動状態は変わらない")
    @MainActor
    func dismissingAlertWithoutButtonPreservesScene() async {
        let fixture = RootFeatureFixture()
        var initial = RootFeature.State(appState: Shared<AppState?>(value: fixture.appState))
        initial.$launchState.withLock { $0 = .festival(.guest) }
        initial.map = initial.makeMapState(userRole: .guest)
        initial.alert = .error("接続が切断されました")
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.alert(.dismiss))
        #expect(store.state.alert == nil)
        #expect(store.state.launchState == .festival(.guest))
        #expect(store.state.map != nil)
        await store.finish()
    }

    @Test("Rootのエラー通知を閉じる操作は現在の画面状態を変えずAlertだけ破棄する")
    @MainActor
    func rootAlertAcknowledgementDoesNotChangeScene() async {
        let fixture = RootFeatureFixture()
        var initial = RootFeature.State(appState: Shared<AppState?>(value: fixture.appState))
        initial.$launchState.withLock { $0 = .festival(.guest) }
        initial.map = initial.makeMapState(userRole: .guest)
        initial.alert = .error("サーバーに接続できませんでした")
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.alert(.presented(.okTapped)))
        #expect(store.state.alert == nil)
        #expect(store.state.launchState == .festival(.guest))
        #expect(store.state.map != nil)
        await store.finish()
    }

    @Test("協賛者一覧の再取得結果を同じ祭典・年度のAppStateへ反映する")
    @MainActor
    func refreshSponsorshipCreditsUpdatesAppState() async throws {
        let fixture = RootFeatureFixture()
        let credit = PublicSponsorshipCredit(id: "credit", name: "協賛者", plan: .platinum)
        let response = SponsorshipCreditsResponse(
            festivalId: fixture.festival.id,
            editionId: "edition-2026",
            credits: [credit]
        )
        let usecase = SponsorshipUsecaseSpy(publicSponsorships: response)
        let appState = Shared<AppState?>(value: fixture.appState)
        let role = UserRole.advertiser("owner")
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(role) }
        initial.destination = .advertiserDashboard(
            AdvertiserDashboardFeature.State(userRole: role, appState: appState)
        )
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.sponsorshipUsecase = usecase
        }
        store.exhaustivity = .off

        await store.send(
            .destination(.presented(.advertiserDashboard(.publicSponsorshipCreditsRefreshRequested)))
        )
        await store.finish()

        #expect(appState.wrappedValue?.festivalState.sponsorshipCredits == [credit])
        #expect(appState.wrappedValue?.festivalState.sponsorshipCreditsStatus == .loaded)
        #expect(await usecase.publicSponsorshipLoads == [fixture.festival.id])
        #expect(
            try await usecase.loadPublicSponsorshipsCache(festivalId: fixture.festival.id)?.editionId == "edition-2026"
        )
    }

    @Test("年度が切り替わった応答はAppStateへ反映しない")
    @MainActor
    func refreshSponsorshipCreditsDiscardsWrongEdition() async throws {
        let fixture = RootFeatureFixture()
        let staleCredit = PublicSponsorshipCredit(id: "old-credit", name: "古い協賛者", plan: .gold)
        let response = SponsorshipCreditsResponse(
            festivalId: fixture.festival.id,
            editionId: "edition-2025",
            credits: [staleCredit]
        )
        let usecase = SponsorshipUsecaseSpy(publicSponsorships: response)
        let appState = Shared<AppState?>(value: fixture.appState)
        let role = UserRole.advertiser("owner")
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(role) }
        initial.destination = .advertiserDashboard(
            AdvertiserDashboardFeature.State(userRole: role, appState: appState)
        )
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.sponsorshipUsecase = usecase
        }
        store.exhaustivity = .off

        await store.send(
            .destination(.presented(.advertiserDashboard(.publicSponsorshipCreditsRefreshRequested)))
        )
        await store.finish()

        #expect(appState.wrappedValue?.festivalState.sponsorshipCredits.isEmpty == true)
        #expect(
            appState.wrappedValue?.festivalState.sponsorshipCreditsStatus
                == .failed("年度情報が更新されました。再試行してください。")
        )
        #expect(try await usecase.loadPublicSponsorshipsCache(festivalId: fixture.festival.id) == nil)
    }

    @Test("祭典切替後に届いた古い応答を破棄する")
    @MainActor
    func refreshSponsorshipCreditsDiscardsPreviousFestivalResponse() async {
        let fixture = RootFeatureFixture()
        let nextFestival = Festival(
            id: "next-festival",
            name: "Next Festival",
            subname: "Next Festival",
            base: Coordinate(latitude: 36, longitude: 140)
        )
        let nextEdition = Edition(id: "edition-next", festivalId: nextFestival.id, year: 2027)
        let oldCredit = PublicSponsorshipCredit(id: "old-credit", name: "旧祭典協賛者", plan: .gold)
        let currentCredit = PublicSponsorshipCredit(id: "current-credit", name: "現祭典協賛者", plan: .platinum)
        let gate = SponsorshipCreditsResponseGate()
        let usecase = SponsorshipUsecaseSpy(publicSponsorshipsProvider: { festivalId in
            await gate.response(for: festivalId)
        })
        let appState = Shared<AppState?>(value: fixture.appState)
        let role = UserRole.advertiser("owner")
        var initial = RootFeature.State(appState: appState)
        initial.$launchState.withLock { $0 = .festival(role) }
        initial.destination = .advertiserDashboard(
            AdvertiserDashboardFeature.State(userRole: role, appState: appState)
        )
        let store = TestStore(initialState: initial) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.sponsorshipUsecase = usecase
        }
        store.exhaustivity = .off
        let refresh = RootFeature.Action.destination(
            .presented(.advertiserDashboard(.publicSponsorshipCreditsRefreshRequested))
        )

        await store.send(refresh)
        await gate.waitUntilRequested(fixture.festival.id)

        appState.withLock {
            $0?.festivalState.festival = nextFestival
            $0?.festivalState.edition = nextEdition
        }
        await store.send(refresh)
        await gate.waitUntilRequested(nextFestival.id)

        await gate.resolve(
            SponsorshipCreditsResponse(
                festivalId: nextFestival.id,
                editionId: nextEdition.id,
                credits: [currentCredit]
            ),
            for: nextFestival.id
        )
        await gate.resolve(
            SponsorshipCreditsResponse(
                festivalId: fixture.festival.id,
                editionId: "edition-2026",
                credits: [oldCredit]
            ),
            for: fixture.festival.id
        )
        await store.finish()

        #expect(appState.wrappedValue?.festivalState.festival.id == nextFestival.id)
        #expect(appState.wrappedValue?.festivalState.sponsorshipCredits == [currentCredit])
        #expect(appState.wrappedValue?.festivalState.sponsorshipCreditsStatus == .loaded)
    }

    @Test("取得に失敗しても祭典・年度が一致するキャッシュを使う")
    @MainActor
    func launchUsesMatchingSponsorshipCreditsCacheWhenFetchFails() async {
        let fixture = RootFeatureFixture()
        let response = SponsorshipCreditsResponse(
            festivalId: fixture.festival.id,
            editionId: "edition-2026",
            credits: [PublicSponsorshipCredit(id: "cached-credit", name: "保存済み協賛者", plan: .silver)]
        )
        let usecase = SponsorshipUsecaseSpy(
            publicSponsorshipsFailure: .be(.network("offline")),
            caches: [fixture.festival.id: response]
        )
        let appState = Shared<AppState?>(value: fixture.appState)
        let store = TestStore(initialState: RootFeature.State(appState: appState)) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.sponsorshipUsecase = usecase
        }
        store.exhaustivity = .off

        await store.send(.launchFinished(.festival(.guest), nil))
        await store.finish()

        #expect(appState.wrappedValue?.festivalState.sponsorshipCredits == response.credits)
        guard let status = appState.wrappedValue?.festivalState.sponsorshipCreditsStatus else {
            Issue.record("一覧状態を取得できませんでした。")
            return
        }
        if case .failed = status {
            return
        } else {
            Issue.record("取得失敗が一覧状態へ反映されていません。")
        }
    }

    @Test("年度が確定した起動時に旧年度キャッシュを破棄して表示しない")
    @MainActor
    func launchDiscardsSponsorshipCreditsCacheFromPreviousEdition() async throws {
        let fixture = RootFeatureFixture()
        let oldResponse = SponsorshipCreditsResponse(
            festivalId: fixture.festival.id,
            editionId: "edition-2025",
            credits: [PublicSponsorshipCredit(id: "old-credit", name: "前年度協賛者", plan: .silver)]
        )
        let usecase = SponsorshipUsecaseSpy(
            publicSponsorshipsFailure: .be(.network("offline")),
            caches: [fixture.festival.id: oldResponse]
        )
        let appState = Shared<AppState?>(value: fixture.appState)
        let store = TestStore(initialState: RootFeature.State(appState: appState)) {
            RootFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.sponsorshipUsecase = usecase
        }
        store.exhaustivity = .off

        await store.send(.launchFinished(.festival(.guest), nil))
        await store.finish()

        #expect(appState.wrappedValue?.festivalState.sponsorshipCredits.isEmpty == true)
        #expect(try await usecase.loadPublicSponsorshipsCache(festivalId: fixture.festival.id) == nil)
    }
}

private func rootTestConstantValues() -> ConstantValues {
    ConstantValues(
        apiBaseUrl: "",
        appStatusUrl: "",
        defaultFestivalKey: "festival",
        defaultDistrictKey: "district",
        loginIdKey: "login",
        hasLaunchedBeforeKey: "launched",
        userGuideUrl: "https://example.com/guide",
        contactURL: "https://example.com/contact",
        isLiquidGlassEnabled: false,
        admobAppId: nil,
        publicMapInterstitialAdUnitId: nil,
        publicMapBannerAdUnitId: nil,
        storeCreditProductId500: nil,
        storeCreditProductId1000: nil
    )
}

private actor RootDistrictFetchFailureSpy: FetchDistrictUseCaseProtocol {
    let error: AppError

    init(error: AppError) { self.error = error }

    func callAsFunction(districtId: District.ID) async throws -> DistrictPack {
        throw error
    }

    func fetchAll(festivalId: Festival.ID) async throws -> [District] {
        throw error
    }
}

private actor RootLaunchSuccessSpy: LaunchSceneUseCaseProtocol {
    let result: LaunchState
    private(set) var calls = 0

    init(result: LaunchState) { self.result = result }

    func callAsFunction(appState: Shared<AppState?>?) async -> (LaunchState, StatusCheckResult?) {
        calls += 1
        return (result, nil)
    }
}

private actor RootSignOutSpy: SignOutUseCaseProtocol {
    let result: Result<LaunchState, AppError>
    private(set) var calls = 0

    init(result: Result<LaunchState, AppError>) { self.result = result }

    func callAsFunction(appState: Shared<AppState?>) async throws -> LaunchState {
        calls += 1
        return try result.get()
    }
}
