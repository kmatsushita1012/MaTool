//
//  HeadquarterDistrictListFeature.swift
//  MaTool
//
//  Created by 松下和也 on 2025/05/12.
//

import ComposableArchitecture
import Fallback
import Foundation
import Shared

@Reducer
struct HeadquarterDistrictListFeature {

    @Reducer
    enum Destination {
        case detail(HeadquarterDistrictDetailFeature)
        case create(DistrictCreateFeature)
    }

    @ObservableState
    struct State: Equatable {
        @Shared fileprivate var appState: AppState?

        @Fallback(select: { (state: HeadquarterDistrictListFeature.State) in state.appState?.festivalState.festival })
        @ObservationStateIgnored
        var festival: Festival

        var districts: [District]
        var isDistrictsLoading = false
        var hasLoadedDistricts = false
        var draftDistricts: [District]? = nil
        var isReordering: Bool = false
        var searchText: String = ""

        var loadingDistrictID: District.ID? = nil
        var isReorderingSaving = false
        var isLoading: Bool { isDistrictsLoading || loadingDistrictID != nil || isReorderingSaving }
        var isExportLoading: Bool = false
        var folder: ExportedFolder? = nil
        @Presents var destination: Destination.State?
        @Presents var alert: AlertFeature.State?

        init(_ festival: Festival, appState: Shared<AppState?>) {
            self._appState = appState
            self._festival = festival
            self.districts = appState.wrappedValue?.festivalState.districts ?? []
        }
    }

    enum Action: Equatable, BindableAction {
        case binding(BindingAction<State>)
        case onAppear
        case districtsReceived(AppResult<[District]>)
        case selected(District)
        case createTapped
        case reorderTapped
        case districtMoved(from: IndexSet, to: Int)
        case reorderReceived(AppResult<[District]>)
        case batchExportTapped
        case tableExportTapped
        case selectedReceived(AppResult<District>)
        case batchExportReceived(AppResult<[URL]>)
        case destination(PresentationAction<Destination.Action>)
        case alert(PresentationAction<AlertFeature.Action>)
    }

    @Dependency(FetchRouteUseCaseKey.self) var fetchRouteUseCase
    @Dependency(FetchRoutePackUseCaseKey.self) var fetchRoutePackUseCase
    @Dependency(FetchDistrictUseCaseKey.self) var fetchDistrictUseCase
    @Dependency(LoadDistrictStateUseCaseKey.self) var loadDistrictStateUseCase
    @Dependency(SaveDistrictUseCaseKey.self) var saveDistrictUseCase

    var body: some ReducerOf<HeadquarterDistrictListFeature> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding(\.searchText):
                if state.isReordering {
                    state.searchText = ""
                }
                return .none
            case .binding:
                return .none
            case .onAppear:
                guard !state.hasLoadedDistricts, !state.isDistrictsLoading else { return .none }
                state.isDistrictsLoading = true
                return .task(Action.districtsReceived) { [festivalId = state.festival.id] in
                    try await fetchDistrictUseCase.fetchAll(festivalId: festivalId)
                }
            case .districtsReceived(.success(let districts)):
                state.isDistrictsLoading = false
                state.hasLoadedDistricts = true
                state.districts = districts
                return .none
            case .districtsReceived(.failure(let error)):
                state.isDistrictsLoading = false
                state.alert = AlertFeature.error(error.message)
                return .none
            case .selected(let district):
                guard district.isActive else {
                    state.destination = .detail(.init(district, appState: state.$appState))
                    return .none
                }
                state.loadingDistrictID = district.id
                return .task(Action.selectedReceived) { [appState = state.$appState] in
                    _ = try await loadDistrictStateUseCase(districtId: district.id, appState: appState)
                    return appState.wrappedValue?.district(id: district.id) ?? district
                }
            case .createTapped:
                state.destination = .create(.init(festivalId: state.festival.id, appState: state.$appState))
                return .none
            case .reorderTapped:
                if state.isReordering {
                    let changed = changedDistricts(state)
                    guard !changed.isEmpty else {
                        state.isReordering = false
                        state.draftDistricts = nil
                        return .none
                    }
                    state.isReorderingSaving = true
                    return .task(Action.reorderReceived) { [appState = state.$appState] in
                        var updatedDistricts: [District] = []
                        for district in changed {
                            let updated = try await saveDistrictUseCase(district: district, appState: appState)
                            updatedDistricts.append(updated)
                        }
                        return updatedDistricts
                    }
                } else {
                    guard state.hasLoadedDistricts, state.searchText.isEmpty else { return .none }
                    state.draftDistricts = state.districts.sorted()
                    state.isReordering = true
                    return .none
                }
            case let .districtMoved(from: source, to: destination):
                guard var draftDistricts = state.draftDistricts else { return .none }
                let orders = draftDistricts.map(\.order)
                draftDistricts.move(fromOffsets: source, toOffset: destination)
                for index in draftDistricts.indices {
                    draftDistricts[index].order = orders[index]
                }
                state.draftDistricts = draftDistricts
                return .none
            case .reorderReceived(.success(let updatedDistricts)):
                state.isReorderingSaving = false
                state.isReordering = false
                state.draftDistricts = nil
                for district in updatedDistricts {
                    upsert(district, in: &state.districts)
                }
                return .none
            case .batchExportTapped:
                state.isExportLoading = true
                return batchExportEffect(state, includesRouteMap: true)
            case .tableExportTapped:
                state.isExportLoading = true
                return batchExportEffect(state, includesRouteMap: false)
            case .selectedReceived(.success(let district)):
                state.loadingDistrictID = nil
                state.destination = .detail(.init(district, appState: state.$appState))
                return .none
            case .batchExportReceived(.success(let urls)):
                state.isExportLoading = false
                state.folder = .init(urls)
                return .none
            case .selectedReceived(.failure(let error)),
                .reorderReceived(.failure(let error)),
                .batchExportReceived(.failure(let error)):
                state.loadingDistrictID = nil
                state.isReorderingSaving = false
                state.isExportLoading = false
                state.alert = AlertFeature.error(error.message)
                return .none
            case .destination(.presented(.create(.createReceived(.success(let pack))))):
                upsert(pack.district, in: &state.districts)
                return .none
            case .destination(.presented(.detail(.updateReceived(.success(let district))))):
                upsert(district, in: &state.districts)
                return .none
            case .destination(
                .presented(.detail(.destination(.presented(.reissue(.reissueReceived(.success(let pack)))))))):
                upsert(pack.district, in: &state.districts)
                return .none
            case .destination:
                return .none
            case .alert:
                return .none
            }
        }
        .ifLet(\.$destination, action: \.destination)
        .ifLet(\.$alert, action: \.alert)
    }

    func batchExportEffect(_ state: State, includesRouteMap: Bool) -> Effect<Action> {
        .task(Action.batchExportReceived) {
            var urls: [URL] = []
            //非同期並列にするとBEでアクセス過多
            for district in state.appState?.festivalState.districts ?? [] {
                let suffix = includesRouteMap ? "" : "_行動表"
                let renderer = await PDFRenderer(path: district.pdfFileName(suffix: suffix))
                guard let festivalState = state.appState?.festivalState,
                    let edition = festivalState.edition,
                    let fetchedRoutes = try? await fetchRouteUseCase(
                        districtId: district.id,
                        query: .year(edition.year)
                    )
                else { continue }
                let slots = festivalState.routeSlots(for: fetchedRoutes)
                let routes = slots.compactMap(\.route)
                var routePacks: [RoutePack] = []
                for route in routes {
                    guard let pack = try? await fetchRoutePackUseCase(routeId: route.id) else { continue }
                    routePacks.append(pack)
                }
                let tableSnapshotter = await ActionTableSnapshotter(
                    district: district,
                    slots: slots,
                    routePacks: routePacks,
                    districts: state.appState?.festivalState.districts ?? []
                )
                let tablePages = await tableSnapshotter.takeAll()
                for page in tablePages {
                    await renderer.addPage(with: page)
                }
                guard includesRouteMap else {
                    let url = await renderer.finalize()
                    urls.append(url)
                    continue
                }
                if !routes.isEmpty {
                    for route in routes {
                        guard let pack = routePacks.first(where: { $0.route.id == route.id }),
                            let period = festivalState.periods.first(where: { $0.id == pack.route.periodId }),
                            let snapshotter = try? await RouteSnapshotter(
                                route: pack.route,
                                points: pack.points,
                                district: district,
                                period: period,
                                checkpoints: festivalState.checkpoints,
                                hazardSections: festivalState.hazardSections
                            ),
                            let image = try? await snapshotter.take()
                        else { continue }
                        await renderer.addPage(with: image)
                    }
                }
                let url = await renderer.finalize()
                urls.append(url)
            }
            return urls
        }
    }
}

extension HeadquarterDistrictListFeature.Destination.State: Equatable {}
extension HeadquarterDistrictListFeature.Destination.Action: Equatable {}

private extension HeadquarterDistrictListFeature {
    func upsert(_ district: District, in districts: inout [District]) {
        if let index = districts.firstIndex(where: { $0.id == district.id }) {
            districts[index] = district
        } else {
            districts.append(district)
        }
    }

    func changedDistricts(_ state: State) -> [District] {
        guard let draftDistricts = state.draftDistricts else { return [] }
        let orderMap = Dictionary(uniqueKeysWithValues: state.districts.map { ($0.id, $0.order) })
        return draftDistricts.filter { district in
            orderMap[district.id] != district.order
        }
    }
}

extension HeadquarterDistrictListFeature.State {
    var filteredDistricts: [District] {
        let source: [District]
        if isReordering {
            source = draftDistricts ?? districts.sorted()
        } else {
            source = districts.sorted()
        }
        guard !searchText.isEmpty else { return source }
        return source.filter { $0.name.contains(searchText) }
    }

    var isReorderDisabled: Bool {
        !isReordering && !searchText.isEmpty
    }
}
