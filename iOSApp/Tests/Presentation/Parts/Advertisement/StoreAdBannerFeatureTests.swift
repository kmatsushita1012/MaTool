import ComposableArchitecture
import Foundation
import Clocks
import Shared
import Testing
@testable import iOSApp

struct StoreAdBannerFeatureTests {
    @Test("候補なし・不正な画像URL・取得失敗は表示対象を空にする")
    @MainActor
    func unavailableCandidatesLeaveBannerHidden() async {
        let noCandidateStore = TestStore(initialState: makeAdState()) {
            StoreAdBannerFeature()
        } withDependencies: {
            $0.storeAdBannerUsecase = StoreAdBannerUsecaseSpy(candidate: nil)
        }
        await noCandidateStore.send(.load) { $0.isLoading = true }
        await noCandidateStore.receive(
            .loadReceived(festivalId: "festival", result: .success(nil))
        ) {
            $0.isLoading = false
            $0.hasLoaded = true
        }
        #expect(noCandidateStore.state.candidate == nil)
        await noCandidateStore.finish()

        let invalidCandidate = makeCandidate(imagePath: "file:///tmp/banner.jpg")
        let invalidStore = TestStore(initialState: makeAdState()) {
            StoreAdBannerFeature()
        }
        await invalidStore.send(
            .loadReceived(festivalId: "festival", result: .success(invalidCandidate))
        ) {
            $0.hasLoaded = true
        }
        #expect(invalidStore.state.candidate == nil)
        await invalidStore.finish()

        let error = AppError.be(.network("offline"))
        let failureStore = TestStore(initialState: makeAdState()) {
            StoreAdBannerFeature()
        }
        await failureStore.send(
            .loadReceived(festivalId: "festival", result: .failure(error))
        ) {
            $0.hasLoaded = true
        }
        #expect(failureStore.state.candidate == nil)
        #expect(!failureStore.state.isDismissEnabled)
        await failureStore.finish()
    }

    @Test("画像が実際に表示されてからimpressionと5秒タイマーを開始する")
    @MainActor
    func startsImpressionAndDismissTimerAfterDisplay() async {
        let candidate = makeCandidate()
        let usecase = StoreAdBannerUsecaseSpy(candidate: candidate)
        let clock = TestClock()
        let store = TestStore(initialState: makeAdState()) {
            StoreAdBannerFeature()
        } withDependencies: {
            $0.storeAdBannerUsecase = usecase
            $0.continuousClock = clock
        }
        store.exhaustivity = .off

        await store.send(.load) {
            $0.isLoading = true
        }
        await store.receive(
            .loadReceived(festivalId: "festival", result: .success(candidate))
        ) {
            $0.isLoading = false
            $0.hasLoaded = true
            $0.candidate = candidate
        }
        await store.send(.imageLoaded(candidate.impressionId)) {
            $0.isImageLoaded = true
        }

        await clock.advance(by: .seconds(5))
        #expect(!store.state.isDismissEnabled)
        #expect(await usecase.reportedImpressions.isEmpty)

        await store.send(.imageAppeared(candidate.impressionId)) {
            $0.isImageVisible = true
            $0.hasStartedDisplayingImage = true
        }
        await clock.advance(by: .seconds(5))
        await store.receive(.dismissButtonEnabled(candidate.impressionId)) {
            $0.isDismissEnabled = true
        }

        #expect(await usecase.reportedImpressions == [candidate])
        await store.finish()
    }

    @Test("古い候補の画像イベントは表示・impressionに反映しない")
    @MainActor
    func ignoresStaleImageEvents() async {
        let candidate = makeCandidate()
        let usecase = StoreAdBannerUsecaseSpy(candidate: candidate)
        let clock = TestClock()
        let store = TestStore(initialState: makeAdState()) {
            StoreAdBannerFeature()
        } withDependencies: {
            $0.storeAdBannerUsecase = usecase
            $0.continuousClock = clock
        }
        store.exhaustivity = .off

        await store.send(.load) {
            $0.isLoading = true
        }
        await store.receive(
            .loadReceived(festivalId: "festival", result: .success(candidate))
        ) {
            $0.isLoading = false
            $0.hasLoaded = true
            $0.candidate = candidate
        }
        await store.send(.imageLoaded("stale-impression"))
        await store.send(.imageAppeared("stale-impression"))
        await store.send(.dismissButtonEnabled("stale-impression"))

        #expect(!store.state.isImageLoaded)
        #expect(!store.state.isImageVisible)
        #expect(await usecase.reportedImpressions.isEmpty)
        await store.finish()
    }

    @Test("画像失敗と閉じる操作は一致する広告だけを破棄する")
    @MainActor
    func failedImageAndDismissResetBannerState() async {
        let candidate = makeCandidate()
        let initial = makeAdState()
        var loaded = initial
        loaded.candidate = candidate
        loaded.isImageLoaded = true
        loaded.isImageVisible = true
        loaded.hasStartedDisplayingImage = true
        loaded.isDismissEnabled = true
        let store = TestStore(initialState: loaded) {
            StoreAdBannerFeature()
        } withDependencies: {
            $0.continuousClock = TestClock()
        }
        store.exhaustivity = .off

        await store.send(.dismissTapped("stale-impression"))
        #expect(store.state.candidate == candidate)
        await store.send(.dismissButtonEnabled("stale-impression"))
        await store.send(.imageFailed("stale-impression"))
        #expect(store.state.candidate == candidate)

        await store.send(.imageFailed(candidate.impressionId)) {
            $0.candidate = nil
            $0.isDismissEnabled = false
            $0.isImageLoaded = false
            $0.isImageVisible = false
            $0.hasStartedDisplayingImage = false
        }
        #expect(store.state.candidate == nil)
        await store.finish()

        var dismissible = makeAdState()
        dismissible.candidate = candidate
        dismissible.isImageLoaded = true
        dismissible.isImageVisible = true
        dismissible.hasStartedDisplayingImage = true
        dismissible.isDismissEnabled = true
        let dismissStore = TestStore(initialState: dismissible) {
            StoreAdBannerFeature()
        } withDependencies: {
            $0.continuousClock = TestClock()
        }

        await dismissStore.send(.dismissTapped(candidate.impressionId)) {
            $0.candidate = nil
            $0.isDismissEnabled = false
            $0.isImageLoaded = false
            $0.isImageVisible = false
            $0.hasStartedDisplayingImage = false
        }
        await dismissStore.finish()
    }

    @Test("資格未確認中は候補を取得せず、確認済み資格なしになったら取得を開始する")
    @MainActor
    func waitsForEntitlementConfirmationBeforeLoadingAds() async throws {
        var value = AppStateFixture.state()
        let shared = Shared<AppState?>(value: value)
        let candidate = makeCandidate()
        let usecase = StoreAdBannerUsecaseSpy(candidate: candidate)
        let store = TestStore(
            initialState: StoreAdBannerFeature.State(userRole: .guest, appState: shared)
        ) {
            StoreAdBannerFeature()
        } withDependencies: {
            $0.storeAdBannerUsecase = usecase
        }
        store.exhaustivity = .off

        await store.send(.load) {
            $0.hasLoaded = true
        }
        #expect(await usecase.requestedFestivalIDs.isEmpty)

        let context = try #require(value.sponsorshipEntitlementContext(for: .guest))
        value.festivalState.sponsorshipEntitlement = SponsorshipEntitlement(context: context, plan: nil)
        shared.withLock { $0 = value }
        await store.send(.sponsorshipEligibilityChanged)
        await store.receive(.load) { $0.isLoading = true }
        await store.receive(
            .loadReceived(festivalId: "festival", result: .success(candidate))
        ) {
            $0.isLoading = false
            $0.hasLoaded = true
            $0.candidate = candidate
        }

        #expect(await usecase.requestedFestivalIDs == ["festival"])
        await store.finish()
    }

    @Test("協賛資格へ切り替わると未表示候補を破棄し、実績を送らない")
    @MainActor
    func discardsUnshownCandidateWhenSponsorshipBecomesActive() async throws {
        var value = AppStateFixture.state()
        let context = try #require(value.sponsorshipEntitlementContext(for: .guest))
        value.festivalState.sponsorshipEntitlement = SponsorshipEntitlement(context: context, plan: nil)
        let shared = Shared<AppState?>(value: value)
        let candidate = makeCandidate()
        let usecase = StoreAdBannerUsecaseSpy(candidate: candidate)
        let store = TestStore(
            initialState: StoreAdBannerFeature.State(userRole: .guest, appState: shared)
        ) {
            StoreAdBannerFeature()
        } withDependencies: {
            $0.storeAdBannerUsecase = usecase
            $0.continuousClock = TestClock()
        }
        store.exhaustivity = .off

        await store.send(.load)
        await store.receive(
            .loadReceived(festivalId: "festival", result: .success(candidate))
        )
        value.festivalState.sponsorshipEntitlement = SponsorshipEntitlement(context: context, plan: .silver)
        shared.withLock { $0 = value }
        await store.send(.sponsorshipEligibilityChanged) {
            $0.candidate = nil
            $0.isLoading = false
            $0.isDismissEnabled = false
            $0.isImageLoaded = false
            $0.isImageVisible = false
            $0.hasStartedDisplayingImage = false
            $0.hasLoaded = true
        }

        #expect(store.state.candidate == nil)
        #expect(await usecase.reportedImpressions.isEmpty)
        await store.finish()
    }

    @Test("祭典切替後に旧祭典の取得結果が届いても表示候補にしない")
    @MainActor
    func ignoresBannerResultFromPreviousFestival() async {
        let shared = Shared<AppState?>(value: AppStateFixture.state())
        let store = TestStore(
            initialState: StoreAdBannerFeature.State(userRole: .guest, appState: shared)
        ) {
            StoreAdBannerFeature()
        }
        store.exhaustivity = .off

        shared.withLock { appState in
            appState?.festivalState.festival = Festival(
                id: "next-festival",
                name: "Next Festival",
                subname: "Next Festival",
                base: Coordinate(latitude: 35, longitude: 139)
            )
        }
        let candidate = makeCandidate()
        await store.send(.loadReceived(festivalId: "festival", result: .success(candidate)))

        #expect(store.state.candidate == nil)
        #expect(!store.state.hasLoaded)
        await store.finish()
    }
}

private func makeCandidate(imagePath: String = "https://images.example/banner.jpg") -> AdCandidate {
    AdCandidate(
        storeId: "store",
        festivalId: "festival",
        editionId: "edition",
        placement: .banner,
        imagePath: imagePath,
        updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
        impressionId: "impression",
        impressionToken: "token"
    )
}

private func makeAdState() -> StoreAdBannerFeature.State {
    var appState = AppStateFixture.state()
    let role = UserRole.guest
    if let context = appState.sponsorshipEntitlementContext(for: role) {
        appState.festivalState.sponsorshipEntitlement = SponsorshipEntitlement(context: context, plan: nil)
    }
    return StoreAdBannerFeature.State(
        userRole: role,
        appState: Shared(value: appState)
    )
}
