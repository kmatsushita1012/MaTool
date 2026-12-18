//
//  PublicRouteFeature.swift
//  MaTool
//
//  Created by 松下和也 on 2025/05/04.
//

import ComposableArchitecture
import Fallback
import Foundation
import MapKit
import Shared

@Reducer
struct PublicRouteFeature {

    private enum CancelID {
        case toastDismissal
        case routeLoad
    }

    @CasePathable
    enum Detail: Equatable {
        case point(PointEntry)
    }

    @CasePathable
    enum Replay: Equatable {
        case initial(Route.ID?)
        case ready(Route.ID)
        case start
        case seek(Double)
        case stop
    }

    @ObservableState
    struct State: Equatable {
        struct Float: Equatable {
            let district: District
            let location: FloatLocation
        }

        let districtId: District.ID
        let userRole: UserRole
        @Shared fileprivate var appState: AppState?
        var isRouteLoading: Bool = false
        var isAdSuppressed: Bool {
            guard let appState,
                appState.district(id: districtId)?.festivalId == appState.festivalState.festival.id
            else { return true }
            return appState.shouldSuppressAdvertisements(for: userRole)
        }
        @ObservationStateIgnored var routeLoadGeneration = 0
        var appStateDistrict: District? {
            appState?.district(id: districtId)
        }
        @Fallback(select: { (state: PublicRouteFeature.State) in state.appStateDistrict })
        @ObservationStateIgnored
        var district: District
        var routes: [RouteEntry] {
            appState?.routeEntries(for: districtId) ?? []
        }
        var periods: [Period] {
            appState?.festivalState.periods ?? []
        }
        var selectedRouteId: Route.ID?
        var selected: RouteEntry? {
            appState?.routeEntry(id: selectedRouteId, districtId: districtId)
        }
        var points: [PointEntry] {
            guard let selectedRouteId else { return [] }
            return appState?.pointEntries(for: selectedRouteId, districtId: districtId) ?? []
        }
        var float: FloatEntry? {
            appState?.floatEntry(for: districtId)
        }
        @Shared var mapRegion: MKCoordinateRegion
        @Shared var toast: MapToast?
        var replay: Replay
        var adBanner: StoreAdBannerFeature.State? = nil

        // Navigation
        var detail: Detail?
    }

    @CasePathable
    enum Action: Equatable, BindableAction {
        case onAppear
        case binding(BindingAction<State>)
        case selected(RouteEntry)
        case routeLoaded(routeId: Route.ID, requestGeneration: Int, result: AppResult<RoutePack?>)
        case pointTapped(PointEntry)
        case locationTapped(FloatEntry)
        case userFocusTapped
        case floatFocusTapped
        case userLocationReceived(Coordinate)
        case userLocationFailed(String)
        case toastDismissed
        case replayTapped
        case replayEnded
        case didSeek(Double)
        case adBanner(StoreAdBannerFeature.Action)
    }

    @Dependency(\.mapLocationProvider) var mapLocationProvider
    @Dependency(LoadRouteStateUseCaseKey.self) var loadRouteStateUseCase
    @Dependency(\.continuousClock) var clock
    @Dependency(\.date.now) var now

    var body: some ReducerOf<PublicRouteFeature> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .onAppear:
                var effects: [Effect<Action>] = []
                if state.toast == nil, let toast = state.initialToast(now: now) {
                    state.$toast.withLock { $0 = toast }
                }
                if state.toast != nil {
                    effects.append(toastDismissEffect())
                }
                if let routeId = state.selectedRouteId {
                    state.routeLoadGeneration += 1
                    state.isRouteLoading = true
                    state.replay = .stop
                    effects.append(
                        loadRouteEffect(
                            routeId: routeId,
                            requestGeneration: state.routeLoadGeneration,
                            appState: state.$appState
                        ))
                }
                if let adBanner = state.adBanner,
                    !adBanner.isLoading,
                    !adBanner.hasLoaded
                {
                    effects.append(.send(.adBanner(.load)))
                }
                return .merge(effects)
            case .binding:
                return .none
            case .selected(let entry):
                state.$toast.withLock { $0 = nil }
                state.selectedRouteId = entry.id
                state.routeLoadGeneration += 1
                state.replay = .stop
                state.$mapRegion.withLock { $0 = makeRegion(state.points.map(\.coordinate)) }
                state.isRouteLoading = true
                return .merge(
                    .cancel(id: CancelID.toastDismissal),
                    loadRouteEffect(
                        routeId: entry.id,
                        requestGeneration: state.routeLoadGeneration,
                        appState: state.$appState
                    )
                )
            case .routeLoaded(let routeId, let requestGeneration, .success(let pack)):
                guard requestGeneration == state.routeLoadGeneration,
                    routeId == state.selectedRouteId
                else { return .none }
                state.isRouteLoading = false
                guard let pack, pack.route.id == routeId else {
                    state.replay = .stop
                    return .none
                }
                state.replay = .initial(routeId)
                state.$mapRegion.withLock { $0 = makeRegion(state.points.map(\.coordinate)) }
                return .none
            case .routeLoaded(let routeId, let requestGeneration, .failure(let error)):
                guard requestGeneration == state.routeLoadGeneration,
                    routeId == state.selectedRouteId
                else { return .none }
                state.isRouteLoading = false
                state.replay = .stop
                state.$toast.withLock { $0 = .error(error.message, title: "ルートを取得できませんでした") }
                return toastDismissEffect()
            case .pointTapped(let value):
                state.detail = .point(value)
                return .none
            case .locationTapped:
                return .none
            case .floatFocusTapped:
                if let coordinate = state.float?.floatLocation.coordinate {
                    state.$mapRegion.withLock { $0 = makeRegion(origin: coordinate, spanDelta: spanDelta) }
                    return .none
                }
                state.$toast.withLock { $0 = state.locationUnavailableToast }
                return toastDismissEffect()
            case .replayTapped:
                if state.replay.isRunning {
                    if let routeId = state.selectedRouteId {
                        state.replay = .ready(routeId)
                    } else {
                        state.replay = .stop
                    }
                } else if state.isReplayEnable {
                    state.replay = .start
                }
                return .none
            case .userLocationReceived(let value):
                state.$mapRegion.withLock { $0 = makeRegion(origin: value, spanDelta: spanDelta) }
                return .none
            case .userFocusTapped:
                return .run { send in
                    let result = await mapLocationProvider.getLocation()
                    switch result {
                    case .success(let location):
                        await send(.userLocationReceived(Coordinate.fromCL(location.coordinate)))
                    case .failure(let error):
                        await send(.userLocationFailed(error.asAppError.message))
                    case .loading:
                        await send(.userLocationFailed("現在地を取得できませんでした。"))
                    }
                }
            case .userLocationFailed(let message):
                state.$toast.withLock { $0 = .error(message, title: "現在地を取得できませんでした") }
                return toastDismissEffect()
            case .toastDismissed:
                state.$toast.withLock { $0 = nil }
                return .cancel(id: CancelID.toastDismissal)
            case .didSeek(let value):
                if state.replay.isRunning {
                    state.replay = .seek(value)
                }
                return .none
            case .replayEnded:
                guard state.replay.isRunning, let routeId = state.selectedRouteId else {
                    return .none
                }
                state.replay = .ready(routeId)
                return .none
            case .adBanner:
                return .none
            }
        }
        .ifLet(\.adBanner, action: \.adBanner) {
            StoreAdBannerFeature()
        }
    }

    private func toastDismissEffect() -> Effect<Action> {
        .run { [clock] send in
            try await clock.sleep(for: .seconds(3))
            await send(.toastDismissed)
        }
        .cancellable(id: CancelID.toastDismissal, cancelInFlight: true)
    }

    private func loadRouteEffect(
        routeId: Route.ID,
        requestGeneration: Int,
        appState: Shared<AppState?>
    ) -> Effect<Action> {
        .task({ .routeLoaded(routeId: routeId, requestGeneration: requestGeneration, result: $0) }) {
            try await loadRouteStateUseCase(routeId: routeId, appState: appState)
        }
        .cancellable(id: CancelID.routeLoad, cancelInFlight: true)
    }
}

extension PublicRouteFeature.State {
    var hasDisplayableContent: Bool {
        !routes.isEmpty || float != nil
    }

    init(
        districtId: District.ID,
        district: District,
        routeId: Route.ID?,
        userRole: UserRole = .guest,
        appState: Shared<AppState?>,
        mapRegion: Shared<MKCoordinateRegion>,
        toast: Shared<MapToast?>
    ) {
        self.districtId = districtId
        self.userRole = userRole
        self._appState = appState
        self._district = district
        self.selectedRouteId = routeId
        self._mapRegion = mapRegion
        self._toast = toast
        self.replay = .initial(routeId)
        if let festivalId = appState.wrappedValue?.festivalState.festival.id {
            self.adBanner = StoreAdBannerFeature.State(
                festivalId: festivalId,
                userRole: userRole,
                appState: appState
            )
        }
        let current = appState.wrappedValue
        let district = current?.district(id: districtId)
        let points = current?.routeState(for: routeId)?.points ?? []
        let location = current?.floatLocation(for: districtId)
        if let mapRegion = makeRegion(points: points, location: location, origin: district?.base, spanDelta: spanDelta)
        {
            self.$mapRegion.withLock { $0 = mapRegion }
        }
    }

    var others: [RouteEntry] {
        routes.filter {
            if let selected {
                $0.id != selected.id
            } else {
                false
            }
        }.sorted()
    }

    var isReplayEnable: Bool {
        guard let selectedRouteId,
            selected != nil,
            !isRouteLoading,
            replay.isPrepared(for: selectedRouteId)
        else { return false }
        return !points.isEmpty
    }

    fileprivate func initialToast(now: Date) -> MapToast? {
        if routes.isEmpty {
            return .notice("\(district.name)は経路配信を停止しています")
        }
        return currentLocationToast(now: now)
    }

    fileprivate func currentLocationToast(now: Date) -> MapToast? {
        guard float == nil, appState?.currentPeriod(at: now) != nil else {
            return nil
        }
        return locationUnavailableToast
    }

    fileprivate var locationUnavailableToast: MapToast {
        .notice("\(district.name)は位置配信を停止しています")
    }
}

extension PublicRouteFeature.Replay {
    func isPrepared(for routeId: Route.ID) -> Bool {
        switch self {
        case let .initial(preparedRouteId):
            preparedRouteId == routeId
        case let .ready(preparedRouteId):
            preparedRouteId == routeId
        case .start, .seek:
            true
        case .stop:
            false
        }
    }

    var isRunning: Bool {
        switch self {
        case .start, .seek:
            return true
        case .stop, .initial, .ready:
            return false
        }
    }
}

extension PublicRouteFeature.Detail: Identifiable {
    var id: String {
        switch self {
        case .point(let item):
            return item.id
        }
    }
}
