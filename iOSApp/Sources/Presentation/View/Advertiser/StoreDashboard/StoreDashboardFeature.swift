import ComposableArchitecture
import Shared

@Reducer
struct StoreDashboardFeature {
    @Reducer
    enum Destination {
        case storeEdit(StoreEditFeature)
        case storeAdImage(ImageEditFeature)
    }

    @ObservableState
    struct State: Equatable {
        var store: AdvertiserStore
        let festivals: [Festival]
        var sponsorships: [AdvertiserSponsorship]
        var editions: [Edition]
        var isSponsorshipsConfirmed: Bool
        var isPauseUpdating = false
        var ownerPausedBeforeUpdate: Bool?
        @Presents var destination: Destination.State?
        @Presents var alert: AlertFeature.State?

        init(
            store: AdvertiserStore,
            festivals: [Festival],
            sponsorships: [AdvertiserSponsorship] = [],
            editions: [Edition] = [],
            isSponsorshipsConfirmed: Bool = false
        ) {
            self.store = store
            self.festivals = festivals
            self.sponsorships = sponsorships
            self.editions = editions
            self.isSponsorshipsConfirmed = isSponsorshipsConfirmed
        }

        var sponsorship: AdvertiserSponsorship? {
            sponsorships.first { $0.festivalId == store.festivalId }
        }

        var sponsorshipYear: Int? {
            guard let editionId = sponsorship?.sponsorship.editionId else { return nil }
            return editions.first { $0.id == editionId }?.year
        }

        var qualificationStatus: String {
            guard isSponsorshipsConfirmed else { return "資格を確認できません" }
            guard let sponsorship else { return "未協賛" }
            let plan =
                switch sponsorship.sponsorship.plan {
                case .silver: "Silver"
                case .gold: "Gold"
                case .platinum: "Platinum"
                }
            if let sponsorshipYear { return "\(plan)・\(sponsorshipYear)年度" }
            return "\(plan)・年度確認中"
        }

        var publicationStatus: String {
            if store.moderationStatus == .suspended { return "審査により掲載停止中" }
            if store.ownerPaused { return "一時停止中" }
            guard isSponsorshipsConfirmed else { return "資格未確認" }
            return sponsorship == nil ? "協賛資格がありません" : "公開可能"
        }

        var bannerDeliveryStatus: String { deliveryStatus(for: store.bannerImagePath) }
        var interstitialDeliveryStatus: String { deliveryStatus(for: store.interstitialImagePath) }

        private func deliveryStatus(for imagePath: String?) -> String {
            if store.moderationStatus == .suspended { return "審査により配信停止中" }
            if store.ownerPaused { return "広告配信を一時停止中" }
            guard isSponsorshipsConfirmed else { return "資格未確認" }
            guard let sponsorship else {
                return imagePath == nil ? "未協賛・画像準備可" : "未協賛・画像保存済み"
            }
            guard sponsorship.sponsorship.plan == .platinum else {
                return imagePath == nil ? "Platinum資格が必要・画像準備可" : "Platinum資格が必要・画像保存済み"
            }
            return imagePath == nil ? "画像未設定" : "配信可能"
        }
    }

    @CasePathable
    enum Action: Equatable {
        case bannerTapped
        case interstitialTapped
        case editTapped
        case ownerPausedChanged(Bool)
        case pauseReceived(AppResult<AdvertiserStore>)
        case adImagesSaveReceived(AppResult<AdvertiserStore>)
        case destination(PresentationAction<Destination.Action>)
        case alert(PresentationAction<AlertFeature.Action>)
    }

    @Dependency(\.advertiserStoreUsecase) private var storeUsecase

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .bannerTapped:
                state.destination = .storeAdImage(makeImageEditState(store: state.store, mode: .banner))
                return .none

            case .interstitialTapped:
                state.destination = .storeAdImage(makeImageEditState(store: state.store, mode: .interstitial))
                return .none

            case .editTapped:
                state.destination = .storeEdit(
                    StoreEditFeature.State(store: state.store, festivals: state.festivals))
                return .none

            case .ownerPausedChanged(let isPaused):
                guard !state.isPauseUpdating, state.store.ownerPaused != isPaused else { return .none }
                var updatedStore = state.store
                state.ownerPausedBeforeUpdate = updatedStore.ownerPaused
                updatedStore.ownerPaused = isPaused
                state.store = updatedStore
                state.isPauseUpdating = true
                return .task(Action.pauseReceived) {
                    try await storeUsecase.save(updatedStore)
                }

            case .pauseReceived(.success(let store)):
                state.isPauseUpdating = false
                state.ownerPausedBeforeUpdate = nil
                state.store = store
                return .none

            case .pauseReceived(.failure(let error)):
                state.isPauseUpdating = false
                if let ownerPausedBeforeUpdate = state.ownerPausedBeforeUpdate {
                    state.store.ownerPaused = ownerPausedBeforeUpdate
                }
                state.ownerPausedBeforeUpdate = nil
                state.alert = .error("広告配信状態を更新できませんでした。\n\(error.message)")
                return .none

            case .destination(.presented(.storeAdImage(.closeTapped))):
                state.destination = nil
                return .none

            case .destination(.presented(.storeAdImage(.saveTapped))):
                guard let imageEditor = state.destination?.storeAdImage, !imageEditor.isSaving else { return .none }
                let originalImage = ImagePath(
                    light: state.store.bannerImagePath, dark: state.store.interstitialImagePath)
                guard let image = imageEditor.imagePath(applyingTo: originalImage) else {
                    state.alert = .error("画像のアップロードが完了するまで保存できません。")
                    return .none
                }
                var updatedStore = state.store
                updatedStore.bannerImagePath = image.light
                updatedStore.interstitialImagePath = image.dark
                var savingImageEditor = imageEditor
                savingImageEditor.isSaving = true
                state.destination = .storeAdImage(savingImageEditor)
                return .task(Action.adImagesSaveReceived) {
                    try await storeUsecase.save(updatedStore)
                }

            case .adImagesSaveReceived(.success(let store)):
                state.store = store
                state.destination = nil
                return .none

            case .adImagesSaveReceived(.failure(let error)):
                if var imageEditor = state.destination?.storeAdImage {
                    imageEditor.isSaving = false
                    imageEditor.alert = .error("画像の保存に失敗しました。\n\(error.message)")
                    state.destination = .storeAdImage(imageEditor)
                } else {
                    state.alert = .error("画像の保存に失敗しました。\n\(error.message)")
                }
                return .none

            case .destination(.presented(.storeEdit(.saveReceived(.success(.updated(let store)))))):
                state.store = store
                state.destination = nil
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

    private func makeImageEditState(store: AdvertiserStore, mode: ImageEditFeature.Mode) -> ImageEditFeature.State {
        ImageEditFeature.State(
            targetType: .store,
            targetID: store.id,
            image: ImagePath(light: store.bannerImagePath, dark: store.interstitialImagePath),
            selectedMode: mode
        )
    }
}

extension StoreDashboardFeature.Destination.State: Equatable {}
extension StoreDashboardFeature.Destination.Action: Equatable {}
