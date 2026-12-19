import ComposableArchitecture
import Foundation
import Shared

@Reducer
struct SettingsFeature {

    enum NavigationDestination: Equatable {
        case license
    }

    @Reducer
    enum Destination {
        case login(LoginFeature)
        case advertiserAuth(AdvertiserAuthFeature)
        case sponsorshipCredits(SponsorshipCreditsFeature)
        case silverSponsorship(SilverSponsorshipFeature)
    }

    enum Delegate: Equatable {
        case sceneSelectionChanged(UserRole, Route.ID?)
        case participationChanged(SettingsPreparation)
    }

    enum PendingParticipationChange: Equatable {
        case festival(Festival.ID)
        case district(District.ID?)
    }

    struct ParticipationChangeCompletion: Equatable {
        let didSignOut: Bool
        let error: AppError?
    }

    @ObservableState
    struct State: Equatable {
        var userRole: UserRole
        var appVersion: String
        var festivals: [Festival] = []
        var selectedFestival: Festival? = nil
        var confirmedFestival: Festival? = nil
        var districts: [District] {
            appState?.festivalState.districts.sorted { lhs, rhs in
                if lhs.order != rhs.order {
                    return lhs.order < rhs.order
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            } ?? []
        }
        var selectedDistrict: District? = nil
        var confirmedDistrict: District? = nil
        var isParticipationLoading: Bool = false
        var isSignOutLoading: Bool = false
        var pendingParticipationChange: PendingParticipationChange?
        var navigationDestination: NavigationDestination? = nil
        @Shared fileprivate var appState: AppState?
        @Shared fileprivate var sponsorshipProductCatalog: SponsorshipProductCatalog
        var userGuide: URL? = {
            @Dependency(\.values.userGuideUrl) var userGuideURLString
            return URL(string: userGuideURLString)
        }()

        var contact: URL? = {
            @Dependency(\.values.contactURL) var contactURLString
            return URL(string: contactURLString)
        }()
        #if DEBUG
            @Presents var debugMenu: DebugMenuFeature.State? = nil
        #endif
        @Presents var destination: Destination.State? = nil
        @Presents var alert: AlertFeature.State? = nil
        init(
            selection: SceneSelection,
            festivals: [Festival] = [],
            userRole: UserRole = .guest,
            appState: Shared<AppState?> = Shared(value: nil),
            sponsorshipProductCatalog: Shared<SponsorshipProductCatalog> = Shared(
                value: SponsorshipProductCatalog()
            )
        ) {
            @Dependency(AppVersionUseCaseKey.self) var appVersionUseCase
            self._appState = appState
            self._sponsorshipProductCatalog = sponsorshipProductCatalog
            self.userRole = userRole
            self.appVersion = appVersionUseCase.currentVersion()
            self.festivals = festivals
            let selectedFestival =
                appState.wrappedValue?.festivalState.festival
                ?? festivals.first(where: { $0.id == selection.festivalId })
            let selectedDistrict = selection.districtId.flatMap { districtId in
                appState.wrappedValue?.district(id: districtId)
            }
            self.selectedFestival = selectedFestival
            self.confirmedFestival = selectedFestival
            self.selectedDistrict = selectedDistrict
            self.confirmedDistrict = selectedDistrict
        }
    }

    @CasePathable
    enum Action: Equatable, BindableAction {
        case binding(BindingAction<State>)
        case loginTapped
        case advertiserLoginTapped
        case licenseTapped
        case licenseDismissed
        case silverSponsorshipTapped
        case sponsorshipCreditsTapped
        case publicSponsorshipCreditsRefreshRequested
        case sponsorshipEntitlementRefreshRequested
        #if DEBUG
            case debugMenuTapped
            case debugMenu(PresentationAction<DebugMenuFeature.Action>)
        #endif
        case signOutTapped
        case signOutReceived(AppResult<LaunchState>)
        case festivalSelectReceived(AppResult<FestivalSelectionResult>)
        case districtSelectReceived(AppResult<DistrictSelectionResult>)
        case participationChangeReceived(ParticipationChangeCompletion)
        case delegate(Delegate)
        case destination(PresentationAction<Destination.Action>)
        case alert(PresentationAction<AlertFeature.Action>)
    }

    @Dependency(SelectFestivalUseCaseKey.self) var selectFestivalUseCase
    @Dependency(SelectDistrictUseCaseKey.self) var selectDistrictUseCase
    @Dependency(SignOutUseCaseKey.self) var signOutUseCase

    var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding(\.selectedFestival):
                guard let festival = state.selectedFestival else { return .none }
                guard festival.id != state.confirmedFestival?.id else { return .none }
                if state.userRole != .guest {
                    state.pendingParticipationChange = .festival(festival.id)
                    state.selectedFestival = state.confirmedFestival
                    state.selectedDistrict = state.confirmedDistrict
                    state.alert = AlertFeature.participationChangeConfirmation()
                    return .none
                }
                state.isParticipationLoading = true
                return .task(Action.festivalSelectReceived) { [appState = state.$appState] in
                    try await selectFestivalUseCase(festivalId: festival.id, appState: appState)
                }
                .cancellable(id: SceneSessionCancellationID.active, cancelInFlight: true)
            case .binding(\.selectedDistrict):
                let districtId = state.selectedDistrict?.id
                guard districtId != state.confirmedDistrict?.id else { return .none }
                if state.userRole != .guest {
                    state.pendingParticipationChange = .district(districtId)
                    state.selectedDistrict = state.confirmedDistrict
                    state.alert = AlertFeature.participationChangeConfirmation()
                    return .none
                }
                state.isParticipationLoading = true
                return .task(Action.districtSelectReceived) { [appState = state.$appState] in
                    try await selectDistrictUseCase(districtId: districtId, appState: appState)
                }
                .cancellable(id: SceneSessionCancellationID.active, cancelInFlight: true)
            case .binding:
                return .none
            case .loginTapped:
                state.destination = .login(LoginFeature.State(appState: state.$appState))
                return .none
            case .advertiserLoginTapped:
                state.destination = .advertiserAuth(AdvertiserAuthFeature.State())
                return .none
            #if DEBUG
                case .destination(.presented(.login(.debugLoginSelected(.advertiser)))):
                    state.destination = .advertiserAuth(AdvertiserAuthFeature.State())
                    return .send(.destination(.presented(.advertiserAuth(.debugSignInTapped))))
            #endif
            case .licenseTapped:
                state.navigationDestination = .license
                return .none
            case .licenseDismissed:
                state.navigationDestination = nil
                return .none
            case .silverSponsorshipTapped:
                guard state.userRole == .guest else { return .none }
                state.destination = .silverSponsorship(
                    SilverSponsorshipFeature.State(
                        appState: state.$appState,
                        productCatalog: state.$sponsorshipProductCatalog
                    )
                )
                return .none
            case .sponsorshipCreditsTapped:
                state.destination = .sponsorshipCredits(
                    SponsorshipCreditsFeature.State(appState: state.$appState)
                )
                return .none
            case .publicSponsorshipCreditsRefreshRequested:
                return .none
            case .sponsorshipEntitlementRefreshRequested:
                return .none
            case .destination(.presented(.silverSponsorship(.entitlementRetryTapped))):
                return .send(.sponsorshipEntitlementRefreshRequested)
            case .destination(.presented(.silverSponsorship(.purchaseReceived(.success(let outcome))))),
                .destination(.presented(.silverSponsorship(.recoverReceived(.success(let outcome))))):
                guard outcome.needsEntitlementRefresh else { return .none }
                return sponsorshipRefreshRequested()
            case .destination(.presented(.silverSponsorship(.restoreReceived(.success(let outcome))))):
                guard outcome.needsEntitlementRefresh else { return .none }
                return sponsorshipRefreshRequested()
            #if DEBUG
                case .debugMenuTapped:
                    state.debugMenu = DebugMenuFeature.State()
                    return .none
                case .debugMenu:
                    return .none
            #endif
            case .signOutTapped:
                state.isSignOutLoading = true
                let appState = state.$appState
                return .task(Action.signOutReceived) {
                    try await signOutUseCase(appState: appState)
                }
                .cancellable(id: SceneSessionCancellationID.active, cancelInFlight: true)
            case .signOutReceived(.failure(let error)):
                state.isSignOutLoading = false
                state.alert = AlertFeature.error("情報の取得に失敗しました \(error.message)")
                return .none
            case .signOutReceived(.success(_)):
                state.isSignOutLoading = false
                return .none
            case .festivalSelectReceived(.success(let result)):
                if case .changed = result {
                    state.selectedDistrict = nil
                }
                state.confirmedFestival = state.selectedFestival
                state.confirmedDistrict = state.selectedDistrict
                state.isParticipationLoading = false
                guard case .changed(let userRole) = result else { return .none }
                return .send(.delegate(.sceneSelectionChanged(userRole, nil)))
            case .districtSelectReceived(.success(.selected(let routeId))):
                state.isParticipationLoading = false
                state.confirmedDistrict = state.selectedDistrict
                return .send(.delegate(.sceneSelectionChanged(state.userRole, routeId)))
            case .districtSelectReceived(.success(.unavailable)):
                state.isParticipationLoading = false
                state.selectedDistrict = nil
                state.confirmedDistrict = nil
                return .send(.delegate(.sceneSelectionChanged(state.userRole, nil)))
            case .districtSelectReceived(.success(.notAllowed)):
                state.isParticipationLoading = false
                state.userRole = .guest
                state.selectedDistrict = nil
                state.confirmedDistrict = nil
                return .none
            case .districtSelectReceived(.success(.stale)):
                state.isParticipationLoading = false
                state.selectedDistrict = state.confirmedDistrict
                return .none
            case .participationChangeReceived(let completion):
                state.isParticipationLoading = false
                state.pendingParticipationChange = nil

                guard completion.didSignOut else {
                    if let error = completion.error {
                        state.alert = .error("情報の取得に失敗しました \(error.message)")
                    }
                    return .none
                }

                state.userRole = .guest
                if completion.error == nil {
                    state.selectedFestival =
                        state.appState?.festivalState.festival
                        ?? state.selectedFestival
                    state.selectedDistrict = state.appState?.selectedDistrict
                    state.confirmedFestival = state.selectedFestival
                    state.confirmedDistrict = state.selectedDistrict
                }

                let preparation = SettingsPreparation(
                    festivals: state.festivals,
                    selection: SceneSelection(
                        festivalId: state.selectedFestival?.id,
                        districtId: state.selectedDistrict?.id
                    )
                )
                if let error = completion.error {
                    state.alert = .error("情報の取得に失敗しました \(error.message)")
                }
                return .send(.delegate(.participationChanged(preparation)))
            case .festivalSelectReceived(.failure(let error)):
                state.isParticipationLoading = false
                state.selectedFestival = state.confirmedFestival
                state.selectedDistrict = state.confirmedDistrict
                state.alert = AlertFeature.error("情報の取得に失敗しました \(error.message)")
                return .none
            case .districtSelectReceived(.failure(let error)):
                state.isParticipationLoading = false
                state.selectedDistrict = state.confirmedDistrict
                state.alert = AlertFeature.error("情報の取得に失敗しました \(error.message)")
                return .none
            case .destination:
                return .none
            case .delegate:
                return .none
            case .alert(.presented(.confirmTapped)):
                guard let pendingChange = state.pendingParticipationChange else {
                    state.alert = nil
                    return .none
                }
                state.alert = nil
                state.isParticipationLoading = true
                return .run { [appState = state.$appState] send in
                    var didSignOut = false
                    do {
                        switch pendingChange {
                        case .festival(let festivalId):
                            _ = try await selectFestivalUseCase(
                                festivalId: festivalId,
                                appState: appState,
                                signOutCurrentUser: true
                            )
                            didSignOut = true
                        case .district(let districtId):
                            _ = try await signOutUseCase(appState: appState)
                            didSignOut = true
                            _ = try await selectDistrictUseCase(
                                districtId: districtId,
                                appState: appState
                            )
                        }
                        await send(
                            .participationChangeReceived(
                                .init(
                                    didSignOut: didSignOut,
                                    error: nil
                                )))
                    } catch {
                        await send(
                            .participationChangeReceived(
                                .init(
                                    didSignOut: didSignOut,
                                    error: error.asAppError
                                )))
                    }
                }
                .cancellable(id: SceneSessionCancellationID.active, cancelInFlight: true)
            case .alert(.presented(.cancelTapped)), .alert(.dismiss):
                state.alert = nil
                state.pendingParticipationChange = nil
                state.selectedFestival = state.confirmedFestival
                state.selectedDistrict = state.confirmedDistrict
                return .none
            case .alert:
                state.alert = nil
                return .none
            }
        }
        .ifLet(\.$destination, action: \.destination)
        #if DEBUG
            .ifLet(\.$debugMenu, action: \.debugMenu) {
                DebugMenuFeature()
            }
        #endif
        .ifLet(\.$alert, action: \.alert)
    }
}

struct SettingsPreparation: Equatable {
    let festivals: [Festival]
    let selection: SceneSelection
}

extension SettingsFeature.Destination.State: Equatable {}
extension SettingsFeature.Destination.Action: Equatable {}

private func sponsorshipRefreshRequested() -> Effect<SettingsFeature.Action> {
    .merge(
        .send(.publicSponsorshipCreditsRefreshRequested),
        .send(.sponsorshipEntitlementRefreshRequested)
    )
}

private extension SponsorshipPurchaseOutcome {
    var needsEntitlementRefresh: Bool {
        switch self {
        case .completed, .alreadyClaimed, .revoked: true
        case .pending, .cancelled, .recoveryRequired, .requiresInput, .ignored: false
        }
    }
}

private extension SponsorshipRestoreOutcome {
    var needsEntitlementRefresh: Bool {
        guard case .restored(let results) = self else { return false }
        return results.contains { result in
            switch result {
            case .claimed, .alreadyClaimed, .revoked: true
            case .requiresInput, .failed, .ignored: false
            }
        }
    }
}
