import ComposableArchitecture
import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct StoreDashboardFeatureTests {
    @Test("資格を確認できない状態を未協賛と表示しない")
    func doesNotInferMissingSponsorshipBeforeConfirmation() {
        let unconfirmed = makeState(confirmed: false)
        #expect(unconfirmed.qualificationStatus == "資格を確認できません")
        #expect(unconfirmed.publicationStatus == "資格未確認")
        #expect(unconfirmed.bannerDeliveryStatus == "資格未確認")

        let confirmedWithoutSponsorship = makeState(confirmed: true)
        #expect(confirmedWithoutSponsorship.qualificationStatus == "未協賛")
        #expect(confirmedWithoutSponsorship.publicationStatus == "協賛資格がありません")
        #expect(confirmedWithoutSponsorship.bannerDeliveryStatus == "未協賛・画像準備可")
    }

    @Test("Platinum資格・審査・停止・画像別に公開配信可否を示す")
    func reportsDeliveryEligibilityForEachPlacement() {
        let store = makeStore(bannerImagePath: "banner")
        let sponsorship = AdvertiserSponsorship(
            festivalId: store.festivalId,
            sponsorship: Sponsorship(
                id: "sponsorship", editionId: "edition", ownerId: store.ownerId,
                name: "協賛者", plan: .platinum, grantedAt: .now
            )
        )
        let active = makeState(store: store, confirmed: true, sponsorships: [sponsorship])
        #expect(active.qualificationStatus == "Platinum・2026年度")
        #expect(active.publicationStatus == "公開可能")
        #expect(active.bannerDeliveryStatus == "配信可能")
        #expect(active.interstitialDeliveryStatus == "画像未設定")

        var pausedStore = store
        pausedStore.ownerPaused = true
        let paused = makeState(store: pausedStore, confirmed: true, sponsorships: [sponsorship])
        #expect(paused.publicationStatus == "一時停止中")
        #expect(paused.bannerDeliveryStatus == "広告配信を一時停止中")

        let suspendedStore = AdvertiserStore(
            id: store.id, festivalId: store.festivalId, ownerId: store.ownerId,
            purchaseAccountToken: store.purchaseAccountToken, name: store.name,
            businessHours: store.businessHours, bannerImagePath: "banner", moderationStatus: .suspended
        )
        let suspended = makeState(store: suspendedStore, confirmed: true, sponsorships: [sponsorship])
        #expect(suspended.publicationStatus == "審査により掲載停止中")
        #expect(suspended.bannerDeliveryStatus == "審査により配信停止中")
    }

    @Test("広告画像・店舗編集画面へ遷移する")
    @MainActor
    func opensImageAndEditDestinations() async {
        let model = makeStore()
        let store = makeTestStore(initial: makeState(store: model))
        store.exhaustivity = .off

        await store.send(.bannerTapped)
        #expect(store.state.destination?.storeAdImage?.selectedMode == .banner)
        await store.send(.interstitialTapped)
        #expect(store.state.destination?.storeAdImage?.selectedMode == .interstitial)
        await store.send(.editTapped)
        #expect(store.state.destination?.storeEdit?.store == model)
        await store.finish()
    }

    @Test("店舗の広告停止を保存し、失敗時は変更前の値へ戻す")
    @MainActor
    func pauseChangePersistsAndRollsBack() async {
        let original = makeStore()
        var paused = original
        paused.ownerPaused = true
        let fetcher = StoreDataFetcherSpy(stores: [original], response: paused)
        let store = makeTestStore(initial: makeState(store: original), dataFetcher: fetcher)
        store.exhaustivity = .off

        await store.send(.ownerPausedChanged(true)) {
            $0.store.ownerPaused = true
            $0.ownerPausedBeforeUpdate = false
            $0.isPauseUpdating = true
        }
        await store.receive(.pauseReceived(.success(paused))) {
            $0.isPauseUpdating = false
            $0.ownerPausedBeforeUpdate = nil
            $0.store = paused
        }
        #expect(await fetcher.calls() == [.update(original.id)])

        var rollbackState = makeState(store: paused)
        rollbackState.store.ownerPaused = false
        rollbackState.ownerPausedBeforeUpdate = true
        rollbackState.isPauseUpdating = true
        let rollbackStore = makeTestStore(initial: rollbackState)
        await rollbackStore.send(.pauseReceived(.failure(.be(.network("offline"))))) {
            $0.isPauseUpdating = false
            $0.store.ownerPaused = true
            $0.ownerPausedBeforeUpdate = nil
            $0.alert = AlertFeature.error("広告配信状態を更新できませんでした。\noffline")
        }
        await store.finish()
        await rollbackStore.finish()
    }

    @Test("画像保存の成功・失敗と店舗編集の成功を反映する")
    @MainActor
    func appliesImageAndStoreSaveResults() async {
        let original = makeStore()
        var imageState = makeState(store: original)
        imageState.destination = .storeAdImage(
            ImageEditFeature.State(
                targetType: .store,
                targetID: original.id,
                image: ImagePath(light: original.bannerImagePath, dark: original.interstitialImagePath),
                selectedMode: .banner
            ))
        let store = makeTestStore(initial: imageState)
        let updated = makeStore(name: "Updated", bannerImagePath: "banner")

        await store.send(.adImagesSaveReceived(.success(updated))) {
            $0.store = updated
            $0.destination = nil
        }

        var editState = makeState(store: original)
        editState.destination = .storeEdit(StoreEditFeature.State(store: original, festivals: [festival()]))
        let editStore = makeTestStore(initial: editState)
        await editStore.send(.destination(.presented(.storeEdit(.saveReceived(.success(.updated(updated))))))) {
            $0.store = updated
            $0.destination = nil
        }

        var failedImageState = makeState(store: original)
        var failedImageEditorState = ImageEditFeature.State(
            targetType: .store, targetID: original.id,
            image: ImagePath(light: nil, dark: nil), selectedMode: .banner
        )
        failedImageState.destination = .storeAdImage(failedImageEditorState)
        let failedStore = makeTestStore(initial: failedImageState)
        failedImageEditorState.alert = AlertFeature.error("画像の保存に失敗しました。\noffline")
        await failedStore.send(.adImagesSaveReceived(.failure(.be(.network("offline"))))) {
            $0.destination = .storeAdImage(failedImageEditorState)
        }
        #expect(failedStore.state.destination?.storeAdImage?.alert == AlertFeature.error("画像の保存に失敗しました。\noffline"))
        #expect(failedStore.state.alert == nil)
        await store.finish()
        await editStore.finish()
        await failedStore.finish()
    }

    private func makeState(
        store: AdvertiserStore? = nil,
        confirmed: Bool = false,
        sponsorships: [AdvertiserSponsorship] = []
    ) -> StoreDashboardFeature.State {
        StoreDashboardFeature.State(
            store: store ?? makeStore(),
            festivals: [festival()],
            sponsorships: sponsorships,
            editions: [Edition(id: "edition", festivalId: "festival", year: 2026)],
            isSponsorshipsConfirmed: confirmed
        )
    }

    private func makeTestStore(
        initial: StoreDashboardFeature.State,
        dataFetcher: StoreDataFetcherSpy? = nil
    ) -> TestStore<StoreDashboardFeature.State, StoreDashboardFeature.Action> {
        let storeFetcher = dataFetcher ?? StoreDataFetcherSpy(stores: [], response: makeStore())
        return TestStore(initialState: initial) {
            StoreDashboardFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.advertiserStoreUsecase = AdvertiserStoreUsecase()
            $0[StoreDataFetcherKey.self] = storeFetcher
        }
    }

    private func festival() -> Festival {
        Festival(id: "festival", name: "Festival", subname: "Festival", base: Coordinate(latitude: 35, longitude: 139))
    }

    private func makeStore(
        id: String = "store",
        name: String = "Shop",
        bannerImagePath: String? = nil
    ) -> AdvertiserStore {
        AdvertiserStore(
            id: id, festivalId: "festival", ownerId: "owner",
            purchaseAccountToken: UUID.fixture("00000000-0000-0000-0000-000000000001"),
            name: name, businessHours: "10:00-18:00", bannerImagePath: bannerImagePath
        )
    }
}
