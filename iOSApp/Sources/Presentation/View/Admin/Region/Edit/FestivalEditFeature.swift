//
//  FestivalEditFeature.swift
//  MaTool
//
//  Created by 松下和也 on 2025/04/17.
//

import Foundation
import ComposableArchitecture
import Shared

@Reducer
struct FestivalEditFeature {

    @Reducer
    enum Destination {
        case base(MapCoordinatePickerFeature)
        case checkpoint(CheckpointEditFeature)
        case hazard(HazardSectionFeature)
    }

    @ObservableState
    struct State: Equatable {
        var festival: Festival
        var base: Coordinate?
        var checkpoints: [Checkpoint]
        var hazardSections: [HazardSection]
        var imageEdit: ImageEditFeature.State
        @Shared fileprivate var appState: AppState?
        var isLoading: Bool = false
        var isImageEditPresented = false
        @Presents var destination: Destination.State?
        @Presents var alert: AlertFeature.State?
    }

    @CasePathable
    enum Action: Equatable, BindableAction {
        case binding(BindingAction<State>)
        case saveTapped
        case cancelTapped
        case imageEditTapped
        case imageEdit(ImageEditFeature.Action)
        case baseTapped
        case putReceived(VoidAppResult)
        case onCheckpointEdit(Checkpoint)
        case onCheckpointAdd
        case hazardTapped(HazardSection)
        case hazardCreateTapped
        case destination(PresentationAction<Destination.Action>)
        case alert(PresentationAction<AlertFeature.Action>)
    }

    @Dependency(SaveFestivalUseCaseKey.self) var saveFestivalUseCase
    @Dependency(\.dismiss) var dismiss

    var body: some ReducerOf<FestivalEditFeature> {
        Scope(state: \.imageEdit, action: \.imageEdit) {
            ImageEditFeature()
        }
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                return .none
            case .saveTapped:
                guard !state.isLoading else { return .none }
                guard let image = state.imageEdit.imagePath(applyingTo: state.festival.image) else {
                    state.alert = AlertFeature.error("画像のアップロードが完了するまで保存できません。")
                    return .none
                }
                let name = state.festival.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let subname = state.festival.subname.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else {
                    state.alert = AlertFeature.error("祭典名を1文字以上入力してください。")
                    return .none
                }
                guard !subname.isEmpty else {
                    state.alert = AlertFeature.error("本部名を1文字以上入力してください。")
                    return .none
                }
                guard let base = state.base else {
                    state.alert = AlertFeature.error("本部所在地を設定してください。")
                    return .none
                }
                var updatedFestival = state.festival
                updatedFestival.name = name
                updatedFestival.subname = subname
                updatedFestival.base = base
                updatedFestival.image = image
                state.isLoading = true
                return .task(Action.putReceived) {
                    [
                        festival = updatedFestival, checkpoints = state.checkpoints,
                        hazardSections = state.hazardSections, appState = state.$appState
                    ] in
                    _ = try await saveFestivalUseCase(
                        festival: festival,
                        checkpoints: checkpoints,
                        hazardSections: hazardSections,
                        appState: appState
                    )
                }
            case .cancelTapped:
                state.isImageEditPresented = false
                return .concatenate(.send(.imageEdit(.reset)), .dismiss)
            case .imageEditTapped:
                guard !state.isLoading else { return .none }
                state.isImageEditPresented = true
                return .none
            case .imageEdit(.closeTapped):
                guard !state.imageEdit.isUploading else { return .none }
                state.isImageEditPresented = false
                return .none
            case .baseTapped:
                if let base = state.base {
                    state.destination = .base(
                        MapCoordinatePickerFeature.State(
                            coordinate: base,
                            regionOrigin: base,
                            title: "本部所在地"
                        )
                    )
                } else {
                    state.destination = .base(
                        MapCoordinatePickerFeature.State(
                            coordinate: nil,
                            regionOrigin: state.festival.base,
                            title: "本部所在地"
                        )
                    )
                }
                return .none
            case .putReceived(.failure(let error)):
                state.isLoading = false
                state.alert = AlertFeature.error("保存に失敗しました。\(error.message)")
                return .none
            case .putReceived(.success):
                state.isLoading = false
                state.isImageEditPresented = false
                return .concatenate(.send(.imageEdit(.reset)), .dismiss)
            case .onCheckpointEdit(let item):
                state.destination = .checkpoint(
                    CheckpointEditFeature.State(
                        title: "交差点",
                        item: item
                    )
                )
                return .none
            case .onCheckpointAdd:
                state.destination = .checkpoint(
                    CheckpointEditFeature.State(
                        title: "交差点",
                        item: .init(id: UUID().uuidString, festivalId: state.festival.id)
                    )
                )
                return .none
            case .hazardTapped(let hazard):
                let mapRegion = {
                    if hazard.coordinates.isEmpty {
                        makeRegion(origin: state.base ?? state.festival.base, spanDelta: spanDelta)
                    } else {
                        makeRegion(hazard.coordinates)
                    }
                }()
                state.destination = .hazard(.init(hazard, mapRegion: mapRegion))
                return .none
            case .hazardCreateTapped:
                state.destination = .hazard(
                    .init(
                        .init(id: UUID().uuidString, festivalId: state.festival.id),
                        mapRegion: makeRegion(origin: state.base ?? state.festival.base, spanDelta: spanDelta)))
                return .none
            case .destination(.presented(.base(.doneTapped))):
                state.base = state.destination?.base?.coordinate
                state.destination = nil
                return .none
            case .destination(.presented(.checkpoint(.doneTapped))):
                guard let item = state.destination?.checkpoint?.item else { return .none }
                state.checkpoints.upsert(item)
                state.destination = nil
                return .none
            case .destination(.presented(.checkpoint(.deleteTapped))):
                guard let item = state.destination?.checkpoint?.item else { return .none }
                state.checkpoints.removeAll(of: item)
                state.destination = nil
                return .none
            case .destination(.presented(.hazard(.doneTapped))):
                guard state.destination?.hazard?.isValid ?? false,
                    let item = state.destination?.hazard?.item
                else { return .none }
                state.hazardSections.upsert(item)
                state.destination = nil
                return .none
            case .destination(.presented(.hazard(.deleteTapped))):
                guard let item = state.destination?.hazard?.item else { return .none }
                state.hazardSections.removeAll(of: item)
                state.destination = nil
                return .none
            case .alert(.presented(.okTapped)):
                state.alert = nil
                return .none
            default:
                return .none
            }
        }
        .ifLet(\.$destination, action: \.destination)
        .ifLet(\.$alert, action: \.alert)
    }
}

extension FestivalEditFeature.Destination.State: Equatable {}
extension FestivalEditFeature.Destination.Action: Equatable {}

extension FestivalEditFeature.State {
    init(_ festival: Festival, appState: Shared<AppState?> = Shared(value: nil)) {
        self._appState = appState
        let festivalState = appState.wrappedValue?.festivalState
        let resolvedFestival = festivalState?.festival ?? festival
        self.festival = resolvedFestival
        self.base = resolvedFestival.base
        self.checkpoints = festivalState?.checkpoints ?? []
        self.hazardSections = festivalState?.hazardSections ?? []
        self.imageEdit = ImageEditFeature.State(
            targetType: .festival,
            targetID: resolvedFestival.id,
            image: resolvedFestival.image
        )
    }
}
