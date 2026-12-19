import ComposableArchitecture
import Dependencies
import Shared

@Reducer
struct AdvertiserDashboardFeature {
    @Reducer
    enum Destination {
        case storeCreate(StoreEditFeature)
        case storeDashboard(StoreDashboardFeature)
        case sponsorship(AdvertiserSponsorshipFeature)
        case purchaseHistory(SponsorshipPurchaseHistoryFeature)
        case changePassword(ChangePasswordFeature)
        case updateEmail(UpdateEmailFeature)
        case settings(SettingsFeature)
    }

    @ObservableState
    struct State: Equatable {
        @Shared fileprivate var appState: AppState?
        @Shared var sponsorshipProductCatalog: SponsorshipProductCatalog
        let userRole: UserRole
        var stores: [AdvertiserStore] = []
        var festivals: [Festival] = []
        var sponsorships: [AdvertiserSponsorship] = []
        var editions: [Edition] = []
        var purchaseHistory: [PurchaseHistoryItem] = []
        var hasLoadedStores = false
        var isLoading = false
        var isSponsorshipsLoading = false
        var isPurchaseHistoryLoading = false
        var isSigningOut = false
        var isSettingsLoading = false
        var hasLoadedSponsorships = false
        var hasLoadedPurchaseHistory = false
        var sponsorshipsLoadErrorMessage: String?
        var purchaseHistoryLoadErrorMessage: String?
        var festivalLoadErrorMessage: String?
        @Presents var destination: Destination.State?
        @Presents var alert: AlertFeature.State?

        init(
            userRole: UserRole,
            appState: Shared<AppState?>,
            sponsorshipProductCatalog: Shared<SponsorshipProductCatalog> = Shared(value: SponsorshipProductCatalog())
        ) {
            self._appState = appState
            self._sponsorshipProductCatalog = sponsorshipProductCatalog
            self.userRole = userRole
        }
    }

    @CasePathable
    enum Action: Equatable {
        case onAppear
        case loadReceived(AdvertiserDashboardPreparation)
        case sponsorshipsReceived(AppResult<[AdvertiserSponsorship]>)
        case editionsReceived(AppResult<[Edition]>)
        case purchaseHistoryReceived(AppResult<[PurchaseHistoryItem]>)
        case retrySponsorshipsTapped
        case retryPurchaseHistoryTapped
        case addStoreTapped
        case storeTapped(AdvertiserStore)
        case sponsorshipTapped(AdvertiserSponsorship)
        case addSponsorshipTapped
        case purchaseHistoryTapped
        case changePasswordTapped
        case updateEmailTapped
        case settingsTapped
        case publicSponsorshipCreditsRefreshRequested
        case settingsPrepared(AppResult<SettingsPreparation>)
        case signOutTapped
        case signOutReceived(AppResult<LaunchState>)
        case sponsorshipRefreshReceived(
            SponsorshipEntitlementContext,
            AppResult<SponsorshipCreditsResponse>,
            AppResult<SponsorshipEntitlementResponse>
        )
        case destination(PresentationAction<Destination.Action>)
        case alert(PresentationAction<AlertFeature.Action>)
    }

    @Dependency(\.advertiserDashboardUsecase) private var dashboardUsecase
    @Dependency(\.sponsorshipUsecase) private var sponsorshipUsecase
    @Dependency(\.editionUseCase) private var editionUseCase
    @Dependency(SignOutUseCaseKey.self) private var signOutUseCase
    @Dependency(FetchFestivalListUseCaseKey.self) private var fetchFestivalListUseCase
    @Dependency(GetSceneSelectionUseCaseKey.self) private var getSceneSelectionUseCase

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                var effects: [Effect<Action>] = []
                if !state.isLoading {
                    state.isLoading = true
                    let dashboardUsecase = self.dashboardUsecase
                    effects.append(
                        .run { send in
                            let preparation = await dashboardUsecase()
                            await send(.loadReceived(preparation))
                        })
                }
                if !state.isSponsorshipsLoading && !state.hasLoadedSponsorships {
                    state.isSponsorshipsLoading = true
                    state.sponsorshipsLoadErrorMessage = nil
                    effects.append(loadSponsorshipsEffect())
                }
                if !state.isPurchaseHistoryLoading && !state.hasLoadedPurchaseHistory {
                    state.isPurchaseHistoryLoading = true
                    effects.append(loadPurchaseHistoryEffect())
                }
                return .merge(effects)

            case .loadReceived(let preparation):
                state.isLoading = false
                switch preparation.stores {
                case .success(let stores):
                    state.hasLoadedStores = true
                    state.stores = stores.sorted {
                        $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                    }
                case .failure(let error):
                    state.hasLoadedStores = false
                    state.alert = .error("店舗情報を取得できませんでした。\n\(error.message)")
                }
                var festivalIds: [Festival.ID] = []
                switch preparation.festivals {
                case .success(let festivals):
                    state.festivals = festivals
                    state.festivalLoadErrorMessage = nil
                    festivalIds = festivals.map(\.id)
                case .failure(let error):
                    state.festivalLoadErrorMessage = error.message
                }
                return festivalIds.isEmpty ? .none : loadEditionsEffect(for: festivalIds)

            case .sponsorshipsReceived(.success(let sponsorships)):
                state.isSponsorshipsLoading = false
                state.hasLoadedSponsorships = true
                state.sponsorshipsLoadErrorMessage = nil
                state.sponsorships = sponsorships
                if var destination = state.destination?.sponsorship {
                    destination.sponsorships = sponsorships
                    destination.isSponsorshipsLoading = false
                    destination.hasConfirmedSponsorships = true
                    destination.sponsorshipsErrorMessage = nil
                    state.destination = .sponsorship(destination)
                }
                if var destination = state.destination?.storeDashboard {
                    destination.sponsorships = sponsorships
                    destination.isSponsorshipsConfirmed = true
                    state.destination = .storeDashboard(destination)
                }
                return .none

            case .sponsorshipsReceived(.failure(let error)):
                state.isSponsorshipsLoading = false
                state.hasLoadedSponsorships = false
                state.sponsorshipsLoadErrorMessage = error.message
                if var destination = state.destination?.sponsorship {
                    destination.isSponsorshipsLoading = false
                    destination.hasConfirmedSponsorships = false
                    destination.sponsorshipsErrorMessage = error.message
                    state.destination = .sponsorship(destination)
                }
                if var destination = state.destination?.storeDashboard {
                    destination.isSponsorshipsConfirmed = false
                    state.destination = .storeDashboard(destination)
                }
                return .none

            case .editionsReceived(.success(let editions)):
                state.editions = editions
                if var destination = state.destination?.sponsorship {
                    destination.editions = editions
                    state.destination = .sponsorship(destination)
                }
                if var destination = state.destination?.storeDashboard {
                    destination.editions = editions
                    state.destination = .storeDashboard(destination)
                }
                return .none

            case .editionsReceived(.failure):
                state.editions = []
                if var destination = state.destination?.sponsorship {
                    destination.editions = []
                    state.destination = .sponsorship(destination)
                }
                if var destination = state.destination?.storeDashboard {
                    destination.editions = []
                    state.destination = .storeDashboard(destination)
                }
                return .none

            case .purchaseHistoryReceived(.success(let history)):
                state.isPurchaseHistoryLoading = false
                state.hasLoadedPurchaseHistory = true
                state.purchaseHistoryLoadErrorMessage = nil
                let history = history.sorted { $0.purchasedAt > $1.purchasedAt }
                state.purchaseHistory = history
                if var destination = state.destination?.sponsorship {
                    destination.purchaseHistory = history
                    state.destination = .sponsorship(destination)
                }
                if var destination = state.destination?.purchaseHistory {
                    destination.history = history
                    destination.isLoading = false
                    destination.hasLoaded = true
                    destination.errorMessage = nil
                    state.destination = .purchaseHistory(destination)
                }
                return .none

            case .purchaseHistoryReceived(.failure(let error)):
                state.isPurchaseHistoryLoading = false
                state.purchaseHistoryLoadErrorMessage = error.message
                if var destination = state.destination?.purchaseHistory {
                    destination.isLoading = false
                    destination.hasLoaded = false
                    destination.errorMessage = error.message
                    state.destination = .purchaseHistory(destination)
                }
                return .none

            case .retrySponsorshipsTapped:
                guard !state.isSponsorshipsLoading else { return .none }
                state.isSponsorshipsLoading = true
                state.sponsorshipsLoadErrorMessage = nil
                return loadSponsorshipsEffect()

            case .retryPurchaseHistoryTapped:
                guard !state.isPurchaseHistoryLoading else { return .none }
                state.isPurchaseHistoryLoading = true
                state.purchaseHistoryLoadErrorMessage = nil
                return loadPurchaseHistoryEffect()

            case .addStoreTapped:
                if let errorMessage = state.festivalLoadErrorMessage {
                    state.alert = .error("祭典情報を取得できませんでした。\n\(errorMessage)")
                    return .none
                }
                guard !state.festivals.isEmpty else {
                    state.alert = .error("店舗を登録できる祭典がありません。")
                    return .none
                }
                state.destination = .storeCreate(StoreEditFeature.State(festivals: state.festivals))
                return .none

            case .storeTapped(let store):
                state.destination = .storeDashboard(
                    StoreDashboardFeature.State(
                        store: store,
                        festivals: state.festivals,
                        sponsorships: state.sponsorships,
                        editions: state.editions,
                        isSponsorshipsConfirmed: state.hasLoadedSponsorships
                    ))
                return .none

            case .sponsorshipTapped(let sponsorship):
                state.destination = .sponsorship(makeSponsorshipState(state: state, festivalId: sponsorship.festivalId))
                return .none

            case .addSponsorshipTapped:
                let currentFestivalId = state.appState?.festivalState.festival.id
                state.destination = .sponsorship(makeSponsorshipState(state: state, festivalId: currentFestivalId))
                return .none

            case .purchaseHistoryTapped:
                state.destination = .purchaseHistory(
                    SponsorshipPurchaseHistoryFeature.State(
                        festivals: state.festivals,
                        editions: state.editions,
                        history: state.purchaseHistory,
                        isLoading: state.isPurchaseHistoryLoading,
                        hasLoaded: state.hasLoadedPurchaseHistory,
                        errorMessage: state.purchaseHistoryLoadErrorMessage
                    ))
                return .none

            case .changePasswordTapped:
                state.destination = .changePassword(ChangePasswordFeature.State())
                return .none

            case .updateEmailTapped:
                state.destination = .updateEmail(UpdateEmailFeature.State())
                return .none

            case .settingsTapped:
                guard !state.isSettingsLoading else { return .none }
                state.isSettingsLoading = true
                return .task(Action.settingsPrepared) {
                    let festivals = try await fetchFestivalListUseCase()
                    let selection = getSceneSelectionUseCase()
                    return SettingsPreparation(festivals: festivals, selection: selection)
                }

            case .settingsPrepared(.success(let preparation)):
                state.isSettingsLoading = false
                state.destination = .settings(
                    SettingsFeature.State(
                        selection: preparation.selection,
                        festivals: preparation.festivals,
                        userRole: state.userRole,
                        appState: state.$appState
                    ))
                return .none

            case .settingsPrepared(.failure(let error)):
                state.isSettingsLoading = false
                state.alert = .error("設定画面の準備に失敗しました。\n\(error.message)")
                return .none

            case .publicSponsorshipCreditsRefreshRequested:
                return .none

            case .destination(.presented(.storeCreate(.saveReceived(.success(.created(let store)))))):
                state.stores.upsert(store)
                state.destination = .storeDashboard(
                    StoreDashboardFeature.State(
                        store: store,
                        festivals: state.festivals,
                        sponsorships: state.sponsorships,
                        editions: state.editions,
                        isSponsorshipsConfirmed: state.hasLoadedSponsorships
                    ))
                return .none

            case .destination(.presented(.storeDashboard(let childAction))):
                switch childAction {
                case .pauseReceived(.success(let store)),
                    .destination(.presented(.storeEdit(.saveReceived(.success(.updated(let store)))))),
                    .adImagesSaveReceived(.success(let store)):
                    state.stores.upsert(store)
                default:
                    break
                }
                return .none

            case .destination(.presented(.sponsorship(.onAppear))):
                if !state.hasLoadedSponsorships && !state.isSponsorshipsLoading {
                    state.isSponsorshipsLoading = true
                    state.sponsorshipsLoadErrorMessage = nil
                }
                return .none

            case .destination(.presented(.sponsorship(.retrySponsorshipsTapped))):
                guard !state.isSponsorshipsLoading else { return .none }
                state.isSponsorshipsLoading = true
                state.sponsorshipsLoadErrorMessage = nil
                return .none

            case .destination(.presented(.sponsorship(.sponsorshipsReceived(.success(let sponsorships))))):
                state.sponsorships = sponsorships
                state.isSponsorshipsLoading = false
                state.hasLoadedSponsorships = true
                state.sponsorshipsLoadErrorMessage = nil
                return .none

            case .destination(.presented(.sponsorship(.sponsorshipsReceived(.failure(let error))))):
                state.isSponsorshipsLoading = false
                state.hasLoadedSponsorships = false
                state.sponsorshipsLoadErrorMessage = error.message
                return .none

            case .destination(.presented(.purchaseHistory(.onAppear))):
                if !state.hasLoadedPurchaseHistory && !state.isPurchaseHistoryLoading {
                    state.isPurchaseHistoryLoading = true
                    state.purchaseHistoryLoadErrorMessage = nil
                }
                return .none

            case .destination(.presented(.purchaseHistory(.retryTapped))):
                guard !state.isPurchaseHistoryLoading else { return .none }
                state.isPurchaseHistoryLoading = true
                state.purchaseHistoryLoadErrorMessage = nil
                return .none

            case .destination(.presented(.purchaseHistory(.historyReceived(.success(let history))))):
                let history = history.sorted { $0.purchasedAt > $1.purchasedAt }
                state.purchaseHistory = history
                state.isPurchaseHistoryLoading = false
                state.hasLoadedPurchaseHistory = true
                state.purchaseHistoryLoadErrorMessage = nil
                return .none

            case .destination(.presented(.purchaseHistory(.historyReceived(.failure(let error))))):
                state.isPurchaseHistoryLoading = false
                state.hasLoadedPurchaseHistory = false
                state.purchaseHistoryLoadErrorMessage = error.message
                return .none

            case .destination(.presented(.sponsorship(.purchaseReceived(.success(let completion))))):
                guard completion.didChangeSponsorship else { return .none }
                let sponsorshipEffect = beginSponsorshipRefresh(state: &state)
                let historyEffect = beginPurchaseHistoryRefresh(state: &state)
                return .merge(
                    sponsorshipEffect,
                    historyEffect,
                    entitlementRefreshEffect(state: state, completion: completion)
                )

            case .destination(.presented(.sponsorship(.restoreReceived(.success(let completion))))):
                guard completion.didChangeSponsorship else { return .none }
                let sponsorshipEffect = beginSponsorshipRefresh(state: &state)
                let historyEffect = beginPurchaseHistoryRefresh(state: &state)
                return .merge(
                    sponsorshipEffect,
                    historyEffect,
                    entitlementRefreshEffect(state: state, completion: completion)
                )

            case .destination(.presented(.sponsorship(.recoverReceived(.success(let completion))))):
                guard completion.didChangeSponsorship else { return .none }
                let sponsorshipEffect = beginSponsorshipRefresh(state: &state)
                let historyEffect = beginPurchaseHistoryRefresh(state: &state)
                return .merge(
                    sponsorshipEffect,
                    historyEffect,
                    entitlementRefreshEffect(state: state, completion: completion)
                )

            case .destination(.presented(.changePassword(.received(.success)))):
                state.destination = nil
                state.alert = .success("パスワードが変更されました")
                return .none

            case .signOutTapped:
                guard !state.isSigningOut else { return .none }
                state.isSigningOut = true
                let appState = state.$appState
                return .task(Action.signOutReceived) {
                    try await signOutUseCase(appState: appState)
                }

            case .signOutReceived(.failure(let error)):
                state.isSigningOut = false
                state.alert = .error("ログアウトに失敗しました。\n\(error.message)")
                return .none

            case .signOutReceived(.success):
                state.isSigningOut = false
                return .none

            case .sponsorshipRefreshReceived(let context, let creditsResult, let entitlementResult):
                guard state.appState?.sponsorshipEntitlementContext(for: context.userRole) == context else {
                    return .none
                }
                if case .success(let response) = creditsResult {
                    state.$appState.withLock { appState in
                        guard var updated = appState,
                            updated.sessionId == context.sessionId,
                            updated.festivalState.festival.id == context.festivalId,
                            updated.festivalState.edition?.id == context.editionId
                        else { return }
                        updated.festivalState.sponsorshipCredits = response.credits
                        updated.festivalState.sponsorshipCreditsStatus = .loaded
                        appState = updated
                    }
                }
                if case .success(let response) = entitlementResult {
                    state.$appState.withLock { appState in
                        _ = appState?.refreshSponsorshipEntitlement(context: context, response: response)
                    }
                }
                return .none

            case .destination:
                return .none

            case .alert(.presented(.okTapped)):
                state.alert = nil
                return .none

            case .alert:
                state.alert = nil
                return .none
            }
        }
        .ifLet(\.$destination, action: \.destination)
        .ifLet(\.$alert, action: \.alert)
    }

    private func makeSponsorshipState(state: State, festivalId: Festival.ID?) -> AdvertiserSponsorshipFeature.State {
        var destination = AdvertiserSponsorshipFeature.State(
            festivals: state.festivals,
            initialFestivalId: festivalId,
            userRole: state.userRole,
            appState: state.$appState,
            productCatalog: state.$sponsorshipProductCatalog,
            sponsorships: state.sponsorships,
            editions: state.editions,
            purchaseHistory: state.purchaseHistory,
            storeCounts: Dictionary(grouping: state.stores, by: \.festivalId).mapValues(\.count),
            hasConfirmedSponsorships: state.hasLoadedSponsorships,
            hasLoadedStores: state.hasLoadedStores
        )
        destination.isSponsorshipsLoading = state.isSponsorshipsLoading
        destination.sponsorshipsErrorMessage = state.sponsorshipsLoadErrorMessage
        return destination
    }

    private func loadSponsorshipsEffect() -> Effect<Action> {
        let usecase = self.sponsorshipUsecase
        return .run { send in
            do {
                await send(.sponsorshipsReceived(.success(try await usecase.loadAdvertiserSponsorships())))
            } catch {
                await send(.sponsorshipsReceived(.failure(error.asAppError)))
            }
        }
    }

    private func loadPurchaseHistoryEffect() -> Effect<Action> {
        let usecase = self.sponsorshipUsecase
        return .run { send in
            do {
                await send(.purchaseHistoryReceived(.success(try await usecase.loadAdvertiserPurchases())))
            } catch {
                await send(.purchaseHistoryReceived(.failure(error.asAppError)))
            }
        }
    }

    private func loadEditionsEffect(for festivalIds: [Festival.ID]) -> Effect<Action> {
        let festivalIds = Array(Set(festivalIds))
        let editionUseCase = self.editionUseCase
        return .run { send in
            do {
                var editions: [Edition] = []
                for festivalId in festivalIds {
                    editions += try await editionUseCase.fetchList(festivalID: festivalId).editions
                }
                await send(.editionsReceived(.success(editions)))
            } catch {
                await send(.editionsReceived(.failure(error.asAppError)))
            }
        }
    }

    private func beginSponsorshipRefresh(state: inout State) -> Effect<Action> {
        state.isSponsorshipsLoading = true
        state.sponsorshipsLoadErrorMessage = nil
        if var destination = state.destination?.sponsorship {
            destination.isSponsorshipsLoading = true
            destination.sponsorshipsErrorMessage = nil
            state.destination = .sponsorship(destination)
        }
        return loadSponsorshipsEffect()
    }

    private func beginPurchaseHistoryRefresh(state: inout State) -> Effect<Action> {
        state.isPurchaseHistoryLoading = true
        state.purchaseHistoryLoadErrorMessage = nil
        return loadPurchaseHistoryEffect()
    }

    private func entitlementRefreshEffect(state: State, completion: AdvertiserSponsorshipCompletion) -> Effect<Action> {
        guard let appState = state.appState,
            let context = appState.sponsorshipEntitlementContext(for: state.userRole),
            completion.refreshesEntitlement(for: context)
        else { return .none }

        return .run { [sponsorshipUsecase] send in
            async let credits = task {
                try await sponsorshipUsecase.loadPublicSponsorships(festivalId: context.festivalId)
            }
            async let entitlement = task {
                try await sponsorshipUsecase.fetchCurrentEntitlement(festivalId: context.festivalId)
            }
            let (creditsResult, entitlementResult) = await (credits, entitlement)
            if case .success(let response) = creditsResult {
                try? await sponsorshipUsecase.savePublicSponsorshipsCache(response)
            }
            await send(.sponsorshipRefreshReceived(context, creditsResult, entitlementResult))
        }
    }
}

extension AdvertiserDashboardFeature.Destination.State: Equatable {}
extension AdvertiserDashboardFeature.Destination.Action: Equatable {}
