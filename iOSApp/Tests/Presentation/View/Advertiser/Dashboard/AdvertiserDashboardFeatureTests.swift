import ComposableArchitecture
import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct AdvertiserDashboardFeatureTests {
    @Test("初回表示で店舗と祭典を取得して結果を並べ替える")
    @MainActor
    func loadsDashboard() async {
        let stores = [makeStore(id: "z", name: "zeta"), makeStore(id: "a", name: "Alpha")]
        let festivals = [festival()]
        let spy = AdvertiserDashboardUsecaseSpy(
            preparation: .init(
                stores: .success(stores), festivals: .success(festivals)
            ))
        let store = makeTestStore(initial: makeState()) {
            $0.advertiserDashboardUsecase = spy
        }
        store.exhaustivity = .off

        await store.send(.onAppear) { $0.isLoading = true }
        await store.receive(.loadReceived(.init(stores: .success(stores), festivals: .success(festivals)))) {
            $0.isLoading = false
            $0.stores = [stores[1], stores[0]]
            $0.festivals = festivals
            $0.festivalLoadErrorMessage = nil
        }
        #expect(await spy.callCount == 1)
        await store.finish()
    }

    @Test("読込中はDashboardの再読込を無視する")
    @MainActor
    func ignoresAppearWhileLoading() async {
        var initial = makeState()
        initial.isLoading = true
        let spy = AdvertiserDashboardUsecaseSpy(
            preparation: .init(
                stores: .success([]), festivals: .success([])
            ))
        let store = makeTestStore(initial: initial) {
            $0.advertiserDashboardUsecase = spy
        }

        await store.send(.onAppear)
        #expect(await spy.callCount == 0)
        await store.finish()
    }

    @Test("店舗取得失敗と祭典取得失敗をそれぞれ保持する")
    @MainActor
    func dashboardLoadFailuresAreSeparate() async {
        let error = AppError.be(.network("offline"))
        let store = makeTestStore(initial: makeState())
        await store.send(.loadReceived(.init(stores: .failure(error), festivals: .failure(error)))) {
            $0.isLoading = false
            $0.alert = AlertFeature.error("店舗情報を取得できませんでした。\n\(error.message)")
            $0.festivalLoadErrorMessage = error.message
        }
        #expect(store.state.stores.isEmpty)
        #expect(store.state.festivals.isEmpty)
        await store.finish()
    }

    @Test("店舗追加は祭典情報・登録可能祭典を検証し、店舗編集先を開く")
    @MainActor
    func addStoreValidatesFestivalAvailability() async {
        var state = makeState()
        state.festivalLoadErrorMessage = "offline"
        let errorStore = makeTestStore(initial: state)
        await errorStore.send(.addStoreTapped) {
            $0.alert = AlertFeature.error("祭典情報を取得できませんでした。\noffline")
        }

        state.festivalLoadErrorMessage = nil
        let emptyStore = makeTestStore(initial: state)
        await emptyStore.send(.addStoreTapped) {
            $0.alert = AlertFeature.error("店舗を登録できる祭典がありません。")
        }

        state.festivals = [festival()]
        let availableStore = makeTestStore(initial: state)
        await availableStore.send(.addStoreTapped) {
            $0.destination = .storeCreate(StoreEditFeature.State(festivals: [festival()]))
        }
        await errorStore.finish()
        await emptyStore.finish()
        await availableStore.finish()
    }

    @Test("店舗とパスワード・メール・設定の各編集先へ遷移する")
    @MainActor
    func dashboardNavigationActions() async {
        let currentStore = makeStore(id: "store", name: "Shop")
        let appState = Shared<AppState?>(value: nil)
        let selection = SceneSelection(festivalId: "festival", districtId: nil)
        let fetcher = FetchFestivalListUseCaseSpy(festivals: [festival()])
        let selectionSpy = GetSceneSelectionUseCaseSpy(selection: selection)
        let dashboard = makeTestStore(initial: makeState(festivals: [festival()])) {
            $0[FetchFestivalListUseCaseKey.self] = fetcher
            $0[GetSceneSelectionUseCaseKey.self] = selectionSpy
        }
        dashboard.exhaustivity = .off

        await dashboard.send(.storeTapped(currentStore))
        #expect(dashboard.state.destination?.storeDashboard?.store == currentStore)
        await dashboard.send(.changePasswordTapped)
        #expect(dashboard.state.destination?.changePassword != nil)
        await dashboard.send(.updateEmailTapped)
        #expect(dashboard.state.destination?.updateEmail != nil)
        await dashboard.send(.settingsTapped) { $0.isSettingsLoading = true }
        await dashboard.receive(.settingsPrepared(.success(.init(festivals: [festival()], selection: selection)))) {
            $0.isSettingsLoading = false
            $0.destination = .settings(
                SettingsFeature.State(
                    selection: selection, festivals: [festival()], userRole: .advertiser("owner"), appState: appState
                ))
        }
        #expect(await selectionSpy.callCount == 1)
        await dashboard.finish()
    }

    @Test("設定準備失敗と店舗作成後の遷移・更新を反映する")
    @MainActor
    func settingsFailureAndStoreSaveResults() async {
        let error = AppError.be(.network("offline"))
        var state = makeState()
        state.isSettingsLoading = true
        let store = makeTestStore(initial: state)
        await store.send(.settingsPrepared(.failure(error))) {
            $0.isSettingsLoading = false
            $0.alert = AlertFeature.error("設定画面の準備に失敗しました。\n\(error.message)")
        }

        let created = makeStore(id: "created", name: "New")
        var creating = makeState(festivals: [festival()])
        creating.destination = .storeCreate(StoreEditFeature.State(festivals: [festival()]))
        let creationStore = makeTestStore(initial: creating)
        let createdDashboard = StoreDashboardFeature.State(
            store: created, festivals: [festival()], storeCreditCatalog: creating.$storeCreditCatalog
        )
        await creationStore.send(
            .destination(
                .presented(
                    .storeCreate(
                        .saveReceived(.success(.created(created)))
                    )))
        ) {
            $0.stores = [created]
            $0.destination = .storeDashboard(createdDashboard)
        }
        #expect(creationStore.state.stores == [created])
        #expect(creationStore.state.destination?.storeDashboard?.store == created)

        let updated = makeStore(id: created.id, name: "Updated")
        let updatedDashboard = StoreDashboardFeature.State(
            store: updated, festivals: [festival()], storeCreditCatalog: creating.$storeCreditCatalog
        )
        await creationStore.send(.destination(.presented(.storeDashboard(.adImagesSaveReceived(.success(updated)))))) {
            $0.stores = [updated]
            $0.destination = .storeDashboard(updatedDashboard)
        }
        #expect(creationStore.state.stores == [updated])
        await store.finish()
        await creationStore.finish()
    }

    @Test("サインアウトの結果と子画面成功を処理する")
    @MainActor
    func signOutAndChildCompletion() async {
        let error = AppError.be(.network("offline"))
        let signOutStore = makeTestStore(initial: makeState()) {
            $0[SignOutUseCaseKey.self] = SignOutUseCaseSpy(result: .failure(error))
        }
        await signOutStore.send(.signOutTapped) { $0.isSigningOut = true }
        await signOutStore.receive(.signOutReceived(.failure(error))) {
            $0.isSigningOut = false
            $0.alert = AlertFeature.error("ログアウトに失敗しました。\n\(error.message)")
        }
        await signOutStore.finish()

        var signingOut = makeState()
        signingOut.isSigningOut = true
        let successStore = makeTestStore(initial: signingOut)
        await successStore.send(.signOutReceived(.success(.onboarding))) {
            $0.isSigningOut = false
        }
        await successStore.finish()

        var initial = makeState()
        initial.destination = .changePassword(ChangePasswordFeature.State())
        let childStore = makeTestStore(initial: initial)
        await childStore.send(.destination(.presented(.changePassword(.received(.success))))) {
            $0.destination = nil
            $0.alert = AlertFeature.success("パスワードが変更されました")
        }
        await childStore.send(.alert(.presented(.okTapped))) { $0.alert = nil }
        await childStore.finish()
    }

    @Test("店舗ダッシュボードの保存成功を一覧へ反映し、Alert dismissを処理する")
    @MainActor
    func storeDashboardSaveAndAlertDismiss() async {
        let original = makeStore(id: "store", name: "Shop")
        let updated = makeStore(id: "store", name: "Updated")
        var initial = makeState(festivals: [festival()])
        initial.alert = .success("保存しました")
        var child = StoreDashboardFeature.State(store: original, festivals: [festival()])
        child.destination = .storeEdit(StoreEditFeature.State(store: original, festivals: [festival()]))
        initial.destination = .storeDashboard(child)
        let store = makeTestStore(initial: initial)
        await store.send(
            .destination(
                .presented(
                    .storeDashboard(
                        .destination(
                            .presented(
                                .storeEdit(
                                    .saveReceived(.success(.updated(updated)))
                                ))))))
        ) {
            var updatedChild = child
            updatedChild.store = updated
            updatedChild.destination = nil
            $0.stores = [updated]
            $0.destination = .storeDashboard(updatedChild)
        }
        #expect(store.state.stores == [updated])
        await store.send(.destination(.dismiss)) { $0.destination = nil }
        await store.send(.alert(.dismiss)) { $0.alert = nil }
        await store.finish()
    }

    private func makeState(festivals: [Festival] = []) -> AdvertiserDashboardFeature.State {
        AdvertiserDashboardFeature.State(
            userRole: .advertiser("owner"),
            appState: Shared(value: nil),
            storeCreditCatalog: Shared(value: StoreCreditProductCatalog())
        ).withFestivals(festivals)
    }

    private func makeTestStore(
        initial: AdvertiserDashboardFeature.State,
        dependencies: (inout DependencyValues) -> Void = { _ in }
    ) -> TestStore<AdvertiserDashboardFeature.State, AdvertiserDashboardFeature.Action> {
        TestStore(initialState: initial) {
            AdvertiserDashboardFeature()
        } withDependencies: {
            $0.installTestSpies()
            dependencies(&$0)
        }
    }

    private func festival() -> Festival {
        Festival(id: "festival", name: "Festival", subname: "Festival", base: Coordinate(latitude: 35, longitude: 139))
    }

    private func makeStore(id: String, name: String) -> AdvertiserStore {
        AdvertiserStore(
            id: id, festivalId: "festival", ownerId: "owner",
            purchaseAccountToken: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: name, businessHours: "10:00-18:00"
        )
    }
}

private extension AdvertiserDashboardFeature.State {
    func withFestivals(_ festivals: [Festival]) -> Self {
        var copy = self
        copy.festivals = festivals
        return copy
    }
}
