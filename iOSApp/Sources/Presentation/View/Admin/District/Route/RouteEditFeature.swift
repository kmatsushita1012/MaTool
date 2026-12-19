//
//  RouteEditFeature.swift
//  MaTool
//
//  Created by 松下和也 on 2025/08/01.
//

import ComposableArchitecture
import Foundation
import MapKit
import Shared

@Reducer
struct RouteEditFeature {

    typealias EditMode = RouteEditSession.EditMode
    typealias Operation = RouteEditSession.Operation

    enum Destination: Equatable {
        case preview(ExportedItem)
        case history([EditionRouteGroup])
        case passage
    }

    enum Tab: Equatable {
        case info
        case edit
        case `public`
    }

    enum LoadingAction: Equatable {
        case save
        case delete
        case export
        case history
        case source
    }

    @Reducer
    enum AlertDestination {
        case notice(AlertFeature)
        case delete(AlertFeature)
    }

    @MainActor
    @ObservableState
    struct State: Equatable {
        fileprivate var editingSession: RouteEditSession
        var route: Route { editingSession.route }
        var points: [Point] { editingSession.points }
        var passages: [RoutePassage] { editingSession.passages }
        var mode: EditMode { editingSession.mode }
        var operation: Operation { editingSession.operation }
        var passageInsertIndex: Int? { editingSession.passageInsertIndex }
        var canUndo: Bool { editingSession.canUndo }
        var canRedo: Bool { editingSession.canRedo }

        var district: District
        var festival: Festival
        var period: Period
        @Shared fileprivate var appState: AppState?

        var loadingAction: LoadingAction?
        var isLoading: Bool { loadingAction != nil }
        var isSaving: Bool { loadingAction == .save }
        var isDeleting: Bool { loadingAction == .delete }
        var isExportLoading: Bool { loadingAction == .export }
        var isHistoryLoading: Bool { loadingAction == .history }
        var isSourceLoading: Bool { loadingAction == .source }
        var isSubmitDialogPresented: Bool = false
        var tab: Tab
        var districtAreaOverlays: [DistrictAreaOverlay]
        var isDistrictAreaOverlayVisible: Bool = false
        var region: MKCoordinateRegion
        var size: CGSize?

        // Navigation
        @Presents var point: PointEditFeature.State?
        @Presents var alert: AlertDestination.State? = nil
        var destination: Destination?
    }

    @CasePathable
    enum Action: Equatable, BindableAction {
        case binding(BindingAction<State>)
        case onAppear
        case routeDescriptionChanged(String)
        case routeVisibilityChanged(Visibility)
        case mapLongPressed(Coordinate)
        case pointTapped(PointEntry)
        case districtAreaOverlayTapped
        case autoPassageTapped
        case undoTapped
        case redoTapped
        case saveTapped
        case modified(VoidAppResult)
        case cancelTapped
        case deleteTapped
        case wholeTapped
        case partialTapped
        case copyTapped
        case passageAddTapped
        case passageInsertAboveTapped(Int)
        case passageInsertBelowTapped(Int)
        case passageSelected(districtId: District.ID?, memo: String?)
        case passageMoved(from: IndexSet, to: Int)
        case passageDeleteTapped(Int)
        case sourceSelected(RouteEntry)
        case historyPrepared(AppResult<[EditionRouteGroup]>)
        case saveReceived(VoidAppResult)
        case copyPrepared(AppResult<RoutePack>)
        case deleteReceived(VoidAppResult)
        case previewPrepared(AppResult<ExportedItem>)
        case point(PresentationAction<PointEditFeature.Action>)
        case alert(PresentationAction<AlertDestination.Action>)
    }

    @Dependency(CreateRouteUseCaseKey.self) var createRouteUseCase
    @Dependency(UpdateRouteUseCaseKey.self) var updateRouteUseCase
    @Dependency(DeleteRouteUseCaseKey.self) var deleteRouteUseCase
    @Dependency(FetchRoutePackUseCaseKey.self) var fetchRoutePackUseCase
    @Dependency(FetchRouteHistoryUseCaseKey.self) var fetchRouteHistoryUseCase
    @Dependency(\.dismiss) var dismiss

    var body: some ReducerOf<RouteEditFeature> {
        BindingReducer()
        Reduce { @MainActor state, action in
            switch action {
            case .onAppear:
                if !state.district.isEditable && state.mode != .preview {
                    state.alert = .notice(.notice("\(state.festival.subname)がルートの更新を停止しています。"))
                }
                return .none
            case .routeDescriptionChanged(let description):
                state.editingSession.updateRouteDescription(description)
                return .none
            case .routeVisibilityChanged(let visibility):
                state.editingSession.updateRouteVisibility(visibility)
                return .none
            case .mapLongPressed(let coordinate):
                state.editingSession.handleMapLongPress(at: coordinate)
                return .none
            case .pointTapped(let entry):
                state.point = PointEditFeature.State(
                    entry.point,
                    districtId: state.district.id,
                    appState: state.$appState
                )
                state.editingSession.beginAdding()
                return .none
            case .districtAreaOverlayTapped:
                guard state.canShowDistrictAreaOverlay else { return .none }
                state.isDistrictAreaOverlayVisible.toggle()
                return .none
            case .autoPassageTapped:
                let districts = state.appState?.festivalState.districts ?? []
                let detector = RoutePassageAutoDetector(mode: .includeTouch)
                state.editingSession.replacePassages(
                    detector.makePassages(
                        routeId: state.route.id, points: state.points, districts: districts
                    ))
                return .none
            case .undoTapped:
                state.editingSession.undo()
                return .none
            case .redoTapped:
                state.editingSession.redo()
                return .none
            case .saveTapped:
                let points = state.points.normalized().reindexed()
                do {
                    try points.validate()
                } catch {
                    state.alert = .notice(.error(error.localizedDescription))
                    return .none
                }
                switch state.mode {
                case .preview:
                    return .task(Action.modified) {
                        await dismiss()
                    }
                case .create, .update:
                    state.loadingAction = .save
                    let isCreate = state.mode == .create
                    return .task(Action.saveReceived) { [state, points, appState = state.$appState, isCreate] in
                        if isCreate {
                            _ = try await createRouteUseCase(
                                districtId: state.route.districtId,
                                route: state.route,
                                points: points,
                                passages: state.passages,
                                appState: appState
                            )
                        } else {
                            _ = try await updateRouteUseCase(
                                state.route,
                                points: points,
                                passages: state.passages,
                                appState: appState
                            )
                        }
                        await dismiss()
                    }
                }
            case .modified(.success):
                return .none
            case .modified(.failure(let error)):
                state.alert = .notice(.error(error.localizedDescription))
                return .none
            case .cancelTapped:
                return .dismiss
            case .deleteTapped:
                if !state.isDeleteable {
                    state.alert = .notice(AlertFeature.error("権限がありません"))
                    return .none
                }
                state.alert = .delete(AlertFeature.delete())
                return .none
            case .wholeTapped:
                state.loadingAction = .export
                return .task(Action.previewPrepared) { [state, appState = state.appState] in
                    guard let appState else {
                        throw AppError.export(.notFound("必要な情報の取得に失敗しました。"))
                    }
                    let snapshotter = try await RouteSnapshotter(
                        route: state.route,
                        points: state.points,
                        district: state.district,
                        period: state.period,
                        checkpoints: appState.festivalState.checkpoints,
                        hazardSections: appState.festivalState.hazardSections
                    )
                    let (image, url) = try await snapshotter.take()
                    return ExportedItem(image: image, url: url)
                }
            case .partialTapped:
                guard let size = state.size else {
                    state.alert = .notice(.error("描画範囲の取得に失敗しました。"))
                    return .none
                }
                state.loadingAction = .export
                return .task(Action.previewPrepared) { [state, appState = state.appState] in
                    guard let appState else {
                        throw AppError.export(.notFound("必要な情報の取得に失敗しました。"))
                    }
                    let snapshotter = try await RouteSnapshotter(
                        route: state.route,
                        points: state.points,
                        district: state.district,
                        period: state.period,
                        checkpoints: appState.festivalState.checkpoints,
                        hazardSections: appState.festivalState.hazardSections
                    )
                    let (image, url) = try await snapshotter.take(of: state.region, size: size)
                    return ExportedItem(image: image, url: url)
                }
            case .copyTapped:
                state.loadingAction = .history
                let districtId = state.district.id
                let editionId = state.period.editionId
                return .task(Action.historyPrepared) {
                    guard let editionId else { throw AppError.be(.notFound("日程の年度が見つかりません。")) }
                    return try await fetchRouteHistoryUseCase(districtId: districtId, editionId: editionId)
                }
            case .passageAddTapped:
                state.editingSession.setPassageInsertIndex(nil)
                state.destination = .passage
                return .none
            case .passageInsertAboveTapped(let index):
                state.editingSession.setPassageInsertIndex(index)
                state.destination = .passage
                return .none
            case .passageInsertBelowTapped(let index):
                state.editingSession.setPassageInsertIndex(min(index + 1, state.passages.count))
                state.destination = .passage
                return .none
            case .passageSelected(let districtId, let memo):
                state.editingSession.insertPassage(districtId: districtId, memo: memo)
                state.destination = nil
                return .none
            case .passageDeleteTapped(let index):
                state.editingSession.deletePassage(at: index)
                return .none
            case let .passageMoved(from: source, to: destination):
                state.editingSession.movePassages(from: source, to: destination)
                return .none
            case .sourceSelected(let route):
                state.loadingAction = .source
                return .task(Action.copyPrepared) {
                    try await fetchRoutePackUseCase(routeId: route.id)
                }
            // MARK: - Received
            case .historyPrepared(.success(let entries)):
                state.loadingAction = nil
                state.destination = .history(selectableHistory(entries, excludingRouteId: state.route.id))
                return .none
            case .copyPrepared(.success(let pack)):
                state.loadingAction = nil
                state.destination = nil
                let route = pack.route.copyWith(districtId: state.district.id, periodId: state.period.id)
                let points = pack.points.sorted().copyWith(routeId: route.id).normalized().reindexed()
                let passages = passagesForEditing(pack.passages, districts: state.districts)
                    .sorted { $0.order < $1.order }
                    .copyWith(routeId: route.id)
                    .reindexed()
                state.editingSession.replaceDraft(route: route, points: points, passages: passages)
                let origin = state.district.base ?? state.festival.base
                state.region = makeRegion(points: state.points, origin: origin, spanDelta: spanDelta)
                return .none
            case .previewPrepared(.success(let item)):
                state.destination = .preview(item)
                state.loadingAction = nil
                return .none
            // MARK: - Destination
            case .point(.presented(.moveTapped)):
                if let (point, index) = findPointIndex(state) {
                    state.editingSession.beginMoving(point: point, at: index)
                    state.point = nil
                }
                return .none
            case .point(.presented(.insertBeforeTapped)):
                if let (point, index) = findPointIndex(state) {
                    state.editingSession.beginInserting(point: point, at: index)
                    state.point = nil
                }
                return .none
            case .point(.presented(.insertAfterTapped)):
                if let (point, index) = findPointIndex(state) {
                    state.editingSession.updatePoint(point, at: index)
                    let targetIndex = index + 1
                    if targetIndex < state.points.count {
                        state.editingSession.beginInsertion(at: targetIndex)
                    }
                    state.point = nil
                }
                return .none
            case .point(.presented(.deleteTapped)):
                if let (point, index) = findPointIndex(state, ignoreValidation: true) {
                    state.editingSession.updatePoint(point, at: index)
                    state.editingSession.removePoint(at: index)
                    state.point = nil
                }
                return .none
            case .point(.presented(.doneTapped)):
                if let (point, _) = findPointIndex(state) {
                    state.editingSession.upsertPoint(point)
                    state.point = nil
                }
                return .none
            case .alert(.presented(let destination)):
                switch destination {
                case .notice(.okTapped):
                    state.alert = nil
                    return .none
                case .delete(.okTapped):
                    state.alert = nil
                    state.loadingAction = .delete
                    return .task(Action.deleteReceived) { [routeId = state.route.id, appState = state.$appState] in
                        try await deleteRouteUseCase(routeId: routeId, appState: appState)
                        await dismiss()
                    }
                default:
                    state.alert = nil
                    return .none
                }
            // MARK: - Error
            case .saveReceived(.failure(let error)),
                .deleteReceived(.failure(let error)),
                .historyPrepared(.failure(let error)),
                .copyPrepared(.failure(let error)),
                .previewPrepared(.failure(let error)):
                state.loadingAction = nil
                state.alert = .notice(.error(error))
                return .none
            default:
                return .none
            }
        }
        .ifLet(\.$point, action: \.point) {
            PointEditFeature()
        }
        .ifLet(\.$alert, action: \.alert)
    }
}

extension RouteEditFeature.AlertDestination.State: Equatable {}
extension RouteEditFeature.AlertDestination.Action: Equatable {}

@MainActor
extension RouteEditFeature.State {
    var isSaveable: Bool { mode != .preview }
    var isConfirmDisabled: Bool { false }
    var isDeleteable: Bool { mode == .update }
    var isPartialEnable: Bool { tab != .info }
    var isAutoPassageDisabled: Bool { points.count < 2 }
    var canShowDistrictAreaOverlay: Bool { mode == .preview && !districtAreaOverlays.isEmpty }
    var saveButtonTitle: String {
        switch mode {
        case .preview:
            return "修正"
        case .create, .update:
            return "保存"
        }
    }
    var title: String {
        switch mode {
        case .create:
            return "新規作成"
        case .update:
            return "編集"
        case .preview:
            return "確認と修正"
        }
    }

    var pointEntries: [PointEntry] {
        appState?.pointEntries(for: points, districtId: district.id) ?? []
    }

    var districts: [District] {
        appState?.festivalState.districts ?? []
    }

    var districtsById: [District.ID: District] {
        appState?.districtsById ?? [:]
    }

    var start: Point? {
        points.first
    }

    var end: Point? {
        points.last
    }

    init(
        mode: RouteEditFeature.EditMode,
        route: Route,
        appState: Shared<AppState?> = Shared(value: nil)
    ) throws {
        let routeState = appState.wrappedValue?.routeState(for: route.id)
        guard mode == .create || routeState != nil else {
            throw PresentationError.notFound
        }
        let points = routeState?.points ?? []
        let passages = routeState?.passages ?? []
        try self.init(
            mode: mode,
            draft: RouteDraft(route: route, points: points, passages: passages),
            appState: appState
        )
    }

    init(
        mode: RouteEditFeature.EditMode,
        draft: RouteDraft,
        appState: Shared<AppState?> = Shared(value: nil)
    ) throws {
        guard let current = appState.wrappedValue,
            let district = current.district(id: draft.route.districtId),
            let period = current.period(id: draft.route.periodId)
        else {
            throw PresentationError.notFound
        }
        self._appState = appState
        self.editingSession = RouteEditSession(
            route: draft.route,
            points: draft.points,
            passages: passagesForEditing(draft.passages, districts: current.festivalState.districts),
            mode: mode
        )
        self.district = district
        self.festival = current.festivalState.festival
        self.period = period
        self.districtAreaOverlays = assignDistrictAreaOverlays(districts: current.festivalState.districts)
        let origin = district.base ?? current.festivalState.festival.base
        self.region = makeRegion(points: draft.points, origin: origin, spanDelta: spanDelta)
        self.tab = .info
    }
}

private func passagesForEditing(_ passages: [RoutePassage], districts: [District]) -> [RoutePassage] {
    let participatingDistrictIds = Set(districts.map(\.id))
    return passages.filter { passage in
        guard let districtId = passage.districtId else { return true }
        return participatingDistrictIds.contains(districtId)
    }
}

private extension RouteEditFeature {
    func selectableHistory(
        _ history: [EditionRouteGroup],
        excludingRouteId routeId: Route.ID
    ) -> [EditionRouteGroup] {
        history.compactMap { group in
            let entries = group.entries.filter { $0.id != routeId }
            guard !entries.isEmpty else { return nil }
            return EditionRouteGroup(edition: group.edition, entries: entries)
        }
    }
}

extension RouteEditFeature {
    @MainActor
    func findPointIndex(
        _ state: State,
        ignoreValidation: Bool = false
    ) -> (point: Point, index: Int)? {

        guard let wrapper = state.point else {
            return nil
        }

        if !ignoreValidation {
            do {
                try wrapper.validate()
            } catch {
                return nil
            }
        }

        let point = wrapper.point

        guard let index = state.points.firstIndex(where: { $0.id == point.id }) else {
            return nil
        }

        return (point, index)
    }
}

extension RouteEditFeature.Destination: Identifiable {
    var id: String {
        switch self {
        case .preview(let exportedItem):
            return "preview-\(exportedItem.id)"
        case .history:
            return "history"
        case .passage:
            return "passage"
        }
    }
}
