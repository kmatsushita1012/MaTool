import ComposableArchitecture
import Dependencies
import OSLog
import Shared

private let rootFeatureLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "MaTool", category: "RootFeature")

enum SceneSessionCancellationID {
    case active
    case authenticationExpiredEvents
    case authenticationExpiredSignOut
    case sponsorshipEntitlementRefresh
}

@Reducer
struct RootFeature {
    @Reducer
    enum Destination {
        case settings(SettingsFeature)
        case adminDistrict(DistrictDashboardFeature)
        case adminFestival(FestivalDashboardFeature)
        case advertiserDashboard(AdvertiserDashboardFeature)
    }

    @Reducer
    enum Sheet {
        case festival(FestivalInfoFeature)
        case district(DistrictIntroductionRootFeature)
    }

    @ObservableState
    struct State: Equatable {
        enum Scene: Equatable {
            case loading
            case map
            case onboarding
            case error(String)
        }

        @Shared fileprivate var appState: AppState?
        @Shared var launchState: LaunchState
        @Shared var storeCreditCatalog: StoreCreditProductCatalog
        @Shared var sponsorshipProductCatalog: SponsorshipProductCatalog
        var status: StatusCheckResult?
        var didLaunch = false
        var map: PublicMapFeature.State?
        var onboarding: OnboardingFeature.State?
        @Presents var destination: Destination.State?
        @Presents var sheet: Sheet.State?
        @Presents var alert: AlertFeature.State?
        var isDestinationLoading = false
        var isIntroductionLoading = false
        var isEmergencySignOutLoading = false
        var isAuthenticationExpiredSignOutLoading = false

        var sponsorshipEntitlementContext: SponsorshipEntitlementContext? {
            let userRole: UserRole
            switch launchState {
            case .district(let role, _), .festival(let role): userRole = role
            case .onboarding, .loading, .error: return nil
            }
            return appState?.sponsorshipEntitlementContext(for: userRole)
        }

        var scene: Scene {
            switch launchState {
            case .district, .festival:
                .map
            case .onboarding:
                .onboarding
            case .loading:
                .loading
            case .error(let message):
                .error(message)
            }
        }

        var errorStatus: StatusCheckResult? {
            if case .error = launchState { status } else { nil }
        }

        var normalStatus: StatusCheckResult? {
            if case .error = launchState { nil } else { status }
        }

        init() {
            self._appState = Shared(value: nil)
            self._launchState = Shared(value: .loading)
            self._storeCreditCatalog = Shared(value: StoreCreditProductCatalog())
            self._sponsorshipProductCatalog = Shared(value: SponsorshipProductCatalog())
        }

        init(appState: Shared<AppState?>) {
            self._appState = appState
            self._launchState = Shared(value: .loading)
            self._storeCreditCatalog = Shared(value: StoreCreditProductCatalog())
            self._sponsorshipProductCatalog = Shared(value: SponsorshipProductCatalog())
        }

        func makeMapState(userRole: UserRole, currentRouteId: Route.ID? = nil) -> PublicMapFeature.State? {
            guard let festival = appState?.festivalState.festival else { return nil }
            if let district = appState?.selectedDistrict {
                return PublicMapFeature.State(
                    festival: festival,
                    district: district,
                    routeId: currentRouteId,
                    userRole: userRole,
                    appState: self.$appState
                )
            }
            return PublicMapFeature.State(
                festival: festival,
                userRole: userRole,
                appState: self.$appState
            )
        }

        func makeOnboardingState() -> OnboardingFeature.State {
            OnboardingFeature.State(launchState: self.$launchState, appState: self.$appState)
        }
    }

    @CasePathable
    enum Action: Equatable {
        case launch
        case launchFinished(LaunchState, StatusCheckResult?)
        case storeCreditProductsReceived(AppResult<[StoreCreditProduct]>)
        case sponsorshipProductsReceived(AppResult<[SponsorshipProduct]>)
        case statusDismissed
        case map(PublicMapFeature.Action)
        case onboarding(OnboardingFeature.Action)
        case destination(PresentationAction<Destination.Action>)
        case sheet(PresentationAction<Sheet.Action>)
        case currentLocationTapped
        case routeTapped(District.ID)
        case settingsPrepared(AppResult<SettingsPreparation>)
        case introductionPrepared(AppResult<IntroSheetPreparation>)
        case alert(PresentationAction<AlertFeature.Action>)
        case emergencySignOutReceived(AppResult<LaunchState>)
        case authenticationExpiredReceived(AuthenticationExpiredEvent)
        case authenticationSignOutReceived(ForcedSignOutResult)
        case sceneBecameActive
        case refreshSponsorshipEntitlement
        case sponsorshipEntitlementReceived(SponsorshipEntitlementContext, AppResult<SponsorshipEntitlementResponse>)
    }

    @Dependency(LaunchSceneUseCaseKey.self) private var launchSceneUseCase
    @Dependency(FetchFestivalListUseCaseKey.self) private var fetchFestivalListUseCase
    @Dependency(FetchDistrictUseCaseKey.self) private var fetchDistrictUseCase
    @Dependency(GetSceneSelectionUseCaseKey.self) private var getSceneSelectionUseCase
    @Dependency(SignOutUseCaseKey.self) private var signOutUseCase
    @Dependency(\.authenticationExpiredEventClient) private var authenticationExpiredEventClient
    @Dependency(\.imageCacheClient) private var imageCacheClient
    @Dependency(\.storeCreditUsecase) private var storeCreditUsecase
    @Dependency(\.sponsorshipUsecase) private var sponsorshipUsecase

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .launch:
                guard !state.didLaunch else { return .none }
                state.didLaunch = true
                state.map = nil
                state.onboarding = nil
                state.destination = nil
                state.sheet = nil
                state.$launchState.withLock { $0 = .loading }
                let launchEffect = Effect<Action>.run { [appState = state.$appState] send in
                    let (launchState, status) = await launchSceneUseCase(appState: appState)
                    await send(.launchFinished(launchState, status))
                }
                .cancellable(id: SceneSessionCancellationID.active, cancelInFlight: true)
                let authenticationExpiredEffect = Effect<Action>.run {
                    [authenticationExpiredEventClient] send in
                    for await event in await authenticationExpiredEventClient.events() {
                        await send(.authenticationExpiredReceived(event))
                    }
                }
                .cancellable(id: SceneSessionCancellationID.authenticationExpiredEvents, cancelInFlight: true)
                let productEffect: Effect<Action>
                if state.storeCreditCatalog.hasAttemptedLoad {
                    productEffect = .none
                } else {
                    state.$storeCreditCatalog.withLock {
                        $0.hasAttemptedLoad = true
                        $0.isLoading = true
                    }
                    productEffect = .task(Action.storeCreditProductsReceived) {
                        try await storeCreditUsecase.loadProducts()
                    }
                }
                let sponsorshipProductEffect: Effect<Action>
                if state.sponsorshipProductCatalog.hasAttemptedLoad {
                    sponsorshipProductEffect = .none
                } else {
                    state.$sponsorshipProductCatalog.withLock {
                        $0.hasAttemptedLoad = true
                        $0.isLoading = true
                    }
                    sponsorshipProductEffect = .task(Action.sponsorshipProductsReceived) {
                        try await sponsorshipUsecase.loadProducts()
                    }
                }
                return .merge(launchEffect, authenticationExpiredEffect, productEffect, sponsorshipProductEffect)

            case .sceneBecameActive, .refreshSponsorshipEntitlement:
                guard let context = state.sponsorshipEntitlementContext else {
                    state.$appState.withLock { appState in appState?.clearSponsorshipEntitlement() }
                    let mapEffect: Effect<Action> =
                        state.map == nil
                        ? .none
                        : .send(.map(.sponsorshipEligibilityChanged))
                    return .merge(
                        .cancel(id: SceneSessionCancellationID.sponsorshipEntitlementRefresh),
                        mapEffect
                    )
                }
                state.$appState.withLock { appState in
                    appState?.clearSponsorshipEntitlement(ifNotMatching: context)
                }
                let refreshEffect = Effect<Action>.run { [sponsorshipUsecase] send in
                    do {
                        let response = try await sponsorshipUsecase.fetchCurrentEntitlement(
                            festivalId: context.festivalId
                        )
                        await send(.sponsorshipEntitlementReceived(context, .success(response)))
                    } catch {
                        await send(.sponsorshipEntitlementReceived(context, .failure(error.asAppError)))
                    }
                }
                .cancellable(id: SceneSessionCancellationID.sponsorshipEntitlementRefresh, cancelInFlight: true)
                guard state.map != nil else { return refreshEffect }
                return .merge(refreshEffect, .send(.map(.sponsorshipEligibilityChanged)))

            case .sponsorshipEntitlementReceived(let context, .success(let response)):
                guard state.sponsorshipEntitlementContext == context else { return .none }
                var didUpdateEntitlement = false
                state.$appState.withLock { appState in
                    didUpdateEntitlement =
                        appState?.refreshSponsorshipEntitlement(
                            context: context,
                            response: response
                        ) ?? false
                }
                guard didUpdateEntitlement, state.map != nil else { return .none }
                return .send(.map(.sponsorshipEligibilityChanged))

            case .sponsorshipEntitlementReceived(_, .failure):
                return .none

            case .storeCreditProductsReceived(.success(let products)):
                state.$storeCreditCatalog.withLock {
                    $0.products = products
                    $0.errorMessage = products.isEmpty ? "購入できる商品がありません。" : nil
                    $0.isLoading = false
                }
                return .none

            case .storeCreditProductsReceived(.failure(let error)):
                state.$storeCreditCatalog.withLock {
                    $0.errorMessage = error.message
                    $0.isLoading = false
                }
                return .none

            case .sponsorshipProductsReceived(.success(let products)):
                state.$sponsorshipProductCatalog.withLock {
                    $0.products = products
                    $0.errorMessage = nil
                    $0.isLoading = false
                }
                return .none

            case .sponsorshipProductsReceived(.failure(let error)):
                state.$sponsorshipProductCatalog.withLock {
                    $0.errorMessage = error.message
                    $0.isLoading = false
                }
                return .none

            case .map(.sessionNotAllowed):
                finishSignOut(state: &state, launchState: .festival(.guest))
                return .none

            case .authenticationExpiredReceived(let event):
                guard !state.isAuthenticationExpiredSignOutLoading,
                    let sessionId = state.appState?.sessionId,
                    let userRole = currentUserRole(state.launchState),
                    userRole != .guest
                else { return .none }
                state.isAuthenticationExpiredSignOutLoading = true
                let appState = state.$appState
                return .run { send in
                    let result = await signOutUseCase.forceSignOut(
                        appState: appState,
                        expectedSessionId: sessionId,
                        accessTokenFingerprint: event.accessTokenFingerprint
                    )
                    await send(.authenticationSignOutReceived(result))
                }
                .cancellable(id: SceneSessionCancellationID.authenticationExpiredSignOut, cancelInFlight: true)

            case .authenticationSignOutReceived(.completed(let launchState)):
                state.isAuthenticationExpiredSignOutLoading = false
                finishSignOut(state: &state, launchState: launchState)
                return .none

            case .authenticationSignOutReceived(.ignored):
                state.isAuthenticationExpiredSignOutLoading = false
                return .none

            case .launchFinished(let launchState, let status):
                state.$launchState.withLock { $0 = launchState }
                state.status = status
                switch launchState {
                case .district(let userRole, let routeId):
                    state.map = state.makeMapState(userRole: userRole, currentRouteId: routeId)
                    state.onboarding = nil
                    state.destination = nil
                    return .none
                case .festival(let userRole):
                    state.map = state.makeMapState(userRole: userRole)
                    state.onboarding = nil
                    state.destination = nil
                    return .none
                case .onboarding:
                    state.map = nil
                    state.destination = nil
                    state.onboarding = state.makeOnboardingState()
                    return .send(.onboarding(.onAppear))
                case .loading, .error:
                    state.map = nil
                    state.destination = nil
                    state.onboarding = nil
                    return .none
                }

            case .map(.delegate(.settingsOrAdminTapped)),
                .map(.delegate(.settingsTapped)):
                guard !state.isDestinationLoading && !state.isIntroductionLoading else { return .none }
                guard let userRole = currentUserRole(state.launchState) else { return .none }

                if case .map(.delegate(.settingsOrAdminTapped)) = action {
                    if case .advertiser = userRole {
                        state.destination = .advertiserDashboard(
                            AdvertiserDashboardFeature.State(
                                userRole: userRole,
                                appState: state.$appState,
                                storeCreditCatalog: state.$storeCreditCatalog
                            ))
                        return .none
                    }
                    if userRole != .guest {
                        guard setAdminDestination(state: &state, userRole: userRole) else { return .none }
                        return .none
                    }
                }

                state.isDestinationLoading = true
                return .task(Action.settingsPrepared) {
                    let festivals = try await fetchFestivalListUseCase()
                    let selection = getSceneSelectionUseCase()
                    return SettingsPreparation(festivals: festivals, selection: selection)
                }

            case .map(.delegate(.emergencySignOutTapped)):
                guard !state.isEmergencySignOutLoading else { return .none }
                state.isEmergencySignOutLoading = true
                let appState = state.$appState
                return .task(Action.emergencySignOutReceived) {
                    try await signOutUseCase(appState: appState)
                }

            case .emergencySignOutReceived(.failure(let error)):
                state.isEmergencySignOutLoading = false
                state.alert = .error("ログアウトに失敗しました。 \(error.message)")
                return .none

            case .emergencySignOutReceived(.success(let launchState)):
                state.isEmergencySignOutLoading = false
                finishSignOut(state: &state, launchState: launchState)
                return .none

            case .map(.delegate(.introductionTapped)):
                guard !state.isDestinationLoading && !state.isIntroductionLoading else { return .none }
                guard let festival = state.appState?.festivalState.festival,
                    let map = state.map
                else { return .none }
                let initialDistrictID: District.ID?
                switch map.selectedContent {
                case .locations:
                    initialDistrictID = nil
                case .route(let district):
                    initialDistrictID = district.id
                }
                return prepareIntroduction(state: &state, festival: festival, districtId: initialDistrictID)

            case .map(.destination(.presented(.locations(.floatTapped(let entry))))):
                guard let festival = state.appState?.festivalState.festival else { return .none }
                return prepareIntroduction(
                    state: &state,
                    festival: festival,
                    districtId: entry.district.id,
                    locationTimestamp: entry.floatLocation.timestamp
                )

            case .map(.destination(.presented(.route(.locationTapped(let entry))))):
                guard let festival = state.appState?.festivalState.festival else { return .none }
                return prepareIntroduction(
                    state: &state,
                    festival: festival,
                    districtId: entry.district.id,
                    locationTimestamp: entry.floatLocation.timestamp
                )

            case .map:
                return .none

            case .settingsPrepared(.success(let preparation)):
                state.isDestinationLoading = false
                guard let userRole = currentUserRole(state.launchState) else { return .none }
                state.destination = .settings(
                    SettingsFeature.State(
                        selection: preparation.selection,
                        festivals: preparation.festivals,
                        userRole: userRole,
                        appState: state.$appState
                    ))
                return .none

            case .settingsPrepared(.failure(let error)):
                state.isDestinationLoading = false
                state.alert = .error("設定画面の準備に失敗しました。\n\(error.message)")
                return .none

            case .introductionPrepared(.success(let preparation)):
                state.isIntroductionLoading = false
                switch preparation {
                case .festival(let festival):
                    state.sheet = .festival(
                        FestivalInfoFeature.State(
                            festival,
                            appState: state.$appState
                        ))
                case .district(let festival, let pack, let locationTimestamp):
                    state.sheet = .district(
                        DistrictIntroductionRootFeature.State(
                            pack,
                            festival: festival,
                            locationTimestamp: locationTimestamp,
                            appState: state.$appState
                        ))
                }
                return .none

            case .introductionPrepared(.failure(let error)):
                state.isIntroductionLoading = false
                state.alert = .error(error.message)
                return .none

            case .destination(.presented(.settings(.delegate(.sceneSelectionChanged(let userRole, let routeId))))),
                .destination(
                    .presented(
                        .advertiserDashboard(
                            .destination(
                                .presented(.settings(.delegate(.sceneSelectionChanged(let userRole, let routeId)))))))),
                .destination(
                    .presented(
                        .adminDistrict(
                            .destination(
                                .presented(.settings(.delegate(.sceneSelectionChanged(let userRole, let routeId)))))))),
                .destination(
                    .presented(
                        .adminFestival(
                            .destination(
                                .presented(.settings(.delegate(.sceneSelectionChanged(let userRole, let routeId)))))))):
                updateMapForSceneSelection(state: &state, userRole: userRole, currentRouteId: routeId)
                return .none

            case .destination(.presented(.settings(.delegate(.participationChanged(let preparation))))),
                .destination(
                    .presented(
                        .advertiserDashboard(
                            .destination(.presented(.settings(.delegate(.participationChanged(let preparation)))))))),
                .destination(
                    .presented(
                        .adminDistrict(
                            .destination(.presented(.settings(.delegate(.participationChanged(let preparation)))))))),
                .destination(
                    .presented(
                        .adminFestival(
                            .destination(.presented(.settings(.delegate(.participationChanged(let preparation)))))))):
                let routeId = state.appState?.routeState?.route.id
                updateMapForSceneSelection(state: &state, userRole: .guest, currentRouteId: routeId)
                state.destination = .settings(
                    SettingsFeature.State(
                        selection: preparation.selection,
                        festivals: preparation.festivals,
                        userRole: .guest,
                        appState: state.$appState
                    ))
                return .none

            case .destination(.presented(.settings(let settingsAction))),
                .destination(.presented(.advertiserDashboard(.destination(.presented(.settings(let settingsAction)))))),
                .destination(.presented(.adminDistrict(.destination(.presented(.settings(let settingsAction)))))),
                .destination(.presented(.adminFestival(.destination(.presented(.settings(let settingsAction)))))):
                switch settingsAction {
                case .signOutReceived(.success(let launchState)):
                    finishSignOut(state: &state, launchState: launchState)
                    return .none
                case .destination(.presented(.advertiserAuth(let advertiserAuthAction))):
                    let userRole: UserRole
                    switch advertiserAuthAction {
                    case .received(.success(let role)),
                        .destination(.presented(.signUp(.received(.success(.signedIn(let role)))))):
                        userRole = role
                    default:
                        return .none
                    }
                    guard activateAdvertiserSession(state: &state, userRole: userRole) else {
                        state.alert = .error("広告主としてログインできませんでした")
                        return .none
                    }
                    return .none
                case .destination(.presented(.login(.received(.success(.signedIn(let userRole)))))):
                    rootFeatureLogger.info("login success action reached RootFeature")
                    guard activateAdminSession(state: &state, userRole: userRole) else {
                        rootFeatureLogger.error("admin destination activation failed")
                        return .none
                    }
                    rootFeatureLogger.info("admin destination activated")
                    return .none
                case .districtSelectReceived(.success(.notAllowed)),
                    .destination(.presented(.login(.received(.success(.notAllowed))))),
                    .destination(
                        .presented(.login(.destination(.presented(.confirmSignIn(.received(.success(.notAllowed)))))))):
                    finishSignOut(state: &state, launchState: .festival(.guest))
                    return .none
                case .destination(
                    .presented(
                        .login(.destination(.presented(.confirmSignIn(.received(.success(.signedIn(let userRole))))))))):
                    rootFeatureLogger.info("login success action reached RootFeature")
                    guard activateAdminSession(state: &state, userRole: userRole) else {
                        rootFeatureLogger.error("admin destination activation failed")
                        return .none
                    }
                    rootFeatureLogger.info("admin destination activated")
                    return .none
                default:
                    return .none
                }

            case .destination(.presented(let destinationAction)):
                guard let launchState = destinationAction.signOutLaunchState else { return .none }
                finishSignOut(state: &state, launchState: launchState)
                return .none

            case .destination(.dismiss):
                return .none

            case .currentLocationTapped:
                state.sheet = nil
                return .send(.map(.contentSelected(.locations)))

            case .routeTapped(let districtID):
                state.sheet = nil
                guard let district = state.appState?.district(id: districtID) else { return .none }
                return .send(.map(.contentSelected(.route(district))))

            case .sheet:
                return .none

            case .onboarding(.delegate(.continueAsGuest)):
                guard case .festival(let userRole) = state.launchState else { return .none }
                state.map = state.makeMapState(userRole: userRole)
                state.onboarding = nil
                return .none

            case .onboarding(.delegate(.districtSelected(let routeId))):
                guard case .district(let userRole, _) = state.launchState else { return .none }
                state.map = state.makeMapState(userRole: userRole, currentRouteId: routeId)
                state.onboarding = nil
                return .none

            case .onboarding:
                return .none

            case .statusDismissed:
                state.status = nil
                return .none

            case .alert(.presented(.okTapped)):
                state.alert = nil
                return .none

            case .alert:
                state.alert = nil
                return .none
            }
        }
        .ifLet(\.map, action: \.map) { PublicMapFeature() }
        .ifLet(\.onboarding, action: \.onboarding) { OnboardingFeature() }
        .ifLet(\.$destination, action: \.destination)
        .ifLet(\.$sheet, action: \.sheet)
        .ifLet(\.$alert, action: \.alert)
        .onChange(of: \.sponsorshipEntitlementContext) { oldContext, newContext in
            Reduce { _, _ in
                guard oldContext != newContext else { return .none }
                return .send(.refreshSponsorshipEntitlement)
            }
        }
    }

    private func currentUserRole(_ launchState: LaunchState) -> UserRole? {
        switch launchState {
        case .district(let userRole, _), .festival(let userRole):
            userRole
        case .onboarding, .loading, .error:
            nil
        }
    }

    @discardableResult
    private func activateAdvertiserSession(state: inout State, userRole: UserRole) -> Bool {
        guard case .advertiser = userRole else { return false }
        let currentRouteId = state.appState?.routeState?.route.id
        if state.appState?.selectedDistrict != nil {
            state.$launchState.withLock { $0 = .district(userRole, currentRouteId) }
        } else {
            state.$launchState.withLock { $0 = .festival(userRole) }
        }
        state.map = state.makeMapState(userRole: userRole, currentRouteId: currentRouteId)
        state.sheet = nil
        state.destination = .advertiserDashboard(
            AdvertiserDashboardFeature.State(
                userRole: userRole,
                appState: state.$appState,
                storeCreditCatalog: state.$storeCreditCatalog
            ))
        return true
    }

    private func prepareIntroduction(
        state: inout State,
        festival: Festival,
        districtId: District.ID?,
        locationTimestamp: Date? = nil
    ) -> Effect<Action> {
        guard !state.isIntroductionLoading else { return .none }
        state.isIntroductionLoading = true
        let fetchDistrictUseCase = self.fetchDistrictUseCase
        let imageCacheClient = self.imageCacheClient

        return .run { send in
            do {
                if let districtId {
                    let pack = try await fetchDistrictUseCase(districtId: districtId)
                    await imageCacheClient.preload(paths: [
                        pack.district.image.light,
                        pack.district.image.dark
                    ])
                    await send(.introductionPrepared(.success(.district(festival, pack, locationTimestamp))))
                } else {
                    await imageCacheClient.preload(paths: [festival.image.light, festival.image.dark])
                    await send(.introductionPrepared(.success(.festival(festival))))
                }
            } catch {
                await send(.introductionPrepared(.failure(error.asAppError)))
            }
        }
    }

    @discardableResult
    func setAdminDestination(state: inout State, userRole: UserRole) -> Bool {
        switch userRole {
        case .headquarter(let festivalId):
            guard let festival = state.appState?.festivalState.festival,
                festival.id == festivalId
            else {
                state.alert = .error("情報の取得に失敗しました")
                return false
            }
            state.destination = .adminFestival(.init(festival, appState: state.$appState))
            return true
        case .district(let districtId):
            guard let district = state.appState?.district(id: districtId) else {
                state.alert = .error("情報の取得に失敗しました")
                return false
            }
            state.destination = .adminDistrict(.init(district, appState: state.$appState))
            return true
        case .guest, .advertiser:
            return false
        }
    }

    @discardableResult
    private func activateAdminSession(state: inout State, userRole: UserRole) -> Bool {
        let currentRouteId = state.appState?.routeState?.route.id
        switch userRole {
        case .headquarter:
            state.$launchState.withLock { $0 = .festival(userRole) }
        case .district:
            state.$launchState.withLock { $0 = .district(userRole, currentRouteId) }
        case .guest, .advertiser:
            state.alert = .error("管理者としてログインできませんでした")
            return false
        }
        state.map = state.makeMapState(userRole: userRole, currentRouteId: currentRouteId)
        return setAdminDestination(state: &state, userRole: userRole)
    }

    private func updateMapForSceneSelection(
        state: inout State,
        userRole: UserRole,
        currentRouteId: Route.ID?
    ) {
        let previousRole = currentUserRole(state.launchState)
        guard let festival = state.appState?.festivalState.festival else { return }
        if let district = state.appState?.selectedDistrict {
            state.$launchState.withLock { $0 = .district(userRole, currentRouteId) }
            state.map = PublicMapFeature.State(
                festival: festival,
                district: district,
                routeId: currentRouteId,
                userRole: userRole,
                appState: state.$appState
            )
        } else {
            state.$launchState.withLock { $0 = .festival(userRole) }
            state.map = PublicMapFeature.State(
                festival: festival,
                userRole: userRole,
                appState: state.$appState
            )
        }

        if previousRole != .guest, userRole == .guest {
            state.destination = nil
        }
    }

    private func finishSignOut(state: inout State, launchState: LaunchState) {
        state.$launchState.withLock { $0 = launchState }
        switch launchState {
        case .district(let userRole, let routeId):
            state.map = state.makeMapState(userRole: userRole, currentRouteId: routeId)
            state.onboarding = nil
        case .festival(let userRole):
            state.map = state.makeMapState(userRole: userRole)
            state.onboarding = nil
        case .onboarding:
            state.map = nil
            state.onboarding = state.makeOnboardingState()
        case .loading, .error:
            state.map = nil
            state.onboarding = nil
        }
        state.destination = nil
        state.sheet = nil
    }

}

private extension RootFeature.Destination.Action {
    var signOutLaunchState: LaunchState? {
        switch self {
        case .adminDistrict(.signOutReceived(.success(let launchState))),
            .adminFestival(.signOutReceived(.success(let launchState))),
            .advertiserDashboard(.signOutReceived(.success(let launchState))):
            launchState
        default:
            nil
        }
    }
}

extension RootFeature.Destination.State: Equatable {}
extension RootFeature.Destination.Action: Equatable {}
extension RootFeature.Sheet.State: Equatable {}
extension RootFeature.Sheet.Action: Equatable {}

enum IntroSheetPreparation: Equatable {
    case festival(Festival)
    case district(Festival, DistrictPack, Date?)
}
