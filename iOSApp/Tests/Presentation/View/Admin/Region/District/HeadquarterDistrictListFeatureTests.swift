import ComposableArchitecture
import Foundation
import Shared
import Testing
@testable import iOSApp

struct HeadquarterDistrictListFeatureTests {
    private func fixtures() -> (Festival, AppState, District, District) {
        var a = AppStateFixture.district(id: "a", name: "Alpha")
        a.order = 1
        var b = AppStateFixture.district(id: "b", name: "Bravo")
        b.order = 2
        let state = AppStateFixture.state(districts: [b, a], selectedDistrictId: nil)
        return (AppStateFixture.festival(), state, a, b)
    }

    @Test("画面開始時に認証付き全町取得を一度だけ依頼してFeature内に保持する")
    @MainActor
    func onAppearFetchesAllDistrictsOnce() async {
        let (festival, appState, a, _) = fixtures()
        var inactive = AppStateFixture.district(id: "inactive", name: "Inactive")
        inactive.isActive = false
        let response = [a, inactive]
        let spy = FetchDistrictUseCaseSpy(districts: response)
        let shared = Shared<AppState?>(value: appState)
        let store = TestStore(
            initialState: HeadquarterDistrictListFeature.State(
                festival, appState: shared
            )
        ) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[FetchDistrictUseCaseKey.self] = spy
        }

        await store.send(.onAppear) { $0.isDistrictsLoading = true }
        await store.receive(.districtsReceived(.success(response))) {
            $0.isDistrictsLoading = false
            $0.hasLoadedDistricts = true
            $0.districts = response
        }
        #expect(await spy.requestedFestivalIDs == [festival.id])
        #expect(store.state.districts == response)
        #expect(shared.wrappedValue?.festivalState.districts == appState.festivalState.districts)

        await store.send(.onAppear)
        #expect(await spy.requestedFestivalIDs == [festival.id])
        await store.finish()
    }

    @Test("町一覧取得失敗はローディングを解除してエラーを表示する")
    @MainActor
    func districtListFailureShowsError() async {
        let (festival, appState, _, _) = fixtures()
        var initial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )
        initial.isDistrictsLoading = true
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        let error = AppError.be(.network("offline"))

        await store.send(.districtsReceived(.failure(error))) {
            $0.isDistrictsLoading = false
            $0.alert = AlertFeature.error(error.message)
        }
        await store.finish()
    }

    @Test("町の新規作成画面と警告を閉じても並べ替え途中の下書きを保持する")
    @MainActor
    func childDismissalsPreserveDistrictReorderingDraft() async {
        let (festival, appState, a, b) = fixtures()
        let shared = Shared<AppState?>(value: appState)
        var initial = HeadquarterDistrictListFeature.State(festival, appState: shared)
        initial.draftDistricts = [b, a]
        initial.isReordering = true
        initial.destination = .create(.init(festivalId: festival.id, appState: shared))
        initial.alert = .error("通信エラー")
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.destination(.dismiss))
        #expect(store.state.destination == nil)
        #expect(store.state.draftDistricts?.map(\.id) == [b.id, a.id])
        #expect(store.state.isReordering)
        await store.send(.alert(.dismiss))
        #expect(store.state.alert == nil)
        #expect(store.state.draftDistricts?.map(\.id) == [b.id, a.id])
        await store.finish()
    }

    @Test("検索文字列で地区を絞り込み、並べ替え中はドラフトの順序を使う")
    func filtersDistrictsAndUsesDraftOrder() {
        let (festival, appState, a, b) = fixtures()
        var state = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )

        #expect(state.filteredDistricts.map(\.id) == ["a", "b"])
        state.searchText = "Bravo"
        #expect(state.filteredDistricts.map(\.id) == ["b"])
        #expect(state.isReorderDisabled)

        state.isReordering = true
        state.draftDistricts = [b, a]
        state.searchText = ""
        #expect(state.filteredDistricts.map(\.id) == ["b", "a"])
        #expect(!state.isReorderDisabled)
    }

    @Test("検索中は並べ替えモードを開始できない")
    @MainActor
    func searchPreventsReordering() async {
        let (festival, appState, _, _) = fixtures()
        var initial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )
        initial.searchText = "Alpha"
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }

        await store.send(.reorderTapped)
        #expect(!store.state.isReordering)
        #expect(store.state.draftDistricts == nil)
        await store.finish()
    }

    @Test("並べ替えを開始して変更がなければ保存せず終了する")
    @MainActor
    func entersAndExitsUnchangedReorderMode() async {
        let (festival, appState, a, b) = fixtures()
        var initial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )
        initial.hasLoadedDistricts = true
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }

        await store.send(.reorderTapped) {
            $0.draftDistricts = [a, b]
            $0.isReordering = true
        }
        await store.send(.reorderTapped) {
            $0.isReordering = false
            $0.draftDistricts = nil
        }
        await store.finish()
    }

    @Test("一覧の並び替えは地区固有のOrderを交換し、IDは変更しない")
    @MainActor
    func movedDistrictGetsTargetPositionOrder() async {
        let (festival, appState, a, b) = fixtures()
        var initial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )
        initial.isReordering = true
        initial.draftDistricts = [a, b]
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }

        await store.send(.districtMoved(from: IndexSet(integer: 1), to: 0)) {
            var newB = b
            newB.order = 1
            var newA = a
            newA.order = 2
            $0.draftDistricts = [newB, newA]
        }
        await store.finish()
    }

    @Test("地区選択の失敗時にローディングを解除しエラー内容を示す")
    @MainActor
    func selectedDistrictFailure() async {
        let (festival, appState, a, _) = fixtures()
        var initial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )
        initial.loadingDistrictID = a.id
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        let error = AppError.be(.network("offline"))

        await store.send(.selectedReceived(.failure(error))) {
            $0.loadingDistrictID = nil
            $0.alert = AlertFeature.error(error.message)
        }
        #expect(!store.state.isLoading)
        await store.finish()
    }

    @Test("地区追加アクションは祭典IDを持つ追加画面へ遷移する")
    @MainActor
    func createTappedShowsCreationScreen() async {
        let (festival, appState, _, _) = fixtures()
        let initial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.createTapped)

        #expect(store.state.destination?.create?.festivalId == "festival")
        await store.finish()
    }

    @Test("並べ替え保存成功時にローディングとドラフトを解除する")
    @MainActor
    func successfulReorderClearsDraft() async {
        let (festival, appState, a, b) = fixtures()
        var initial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )
        initial.draftDistricts = [b, a]
        initial.isReordering = true
        initial.isReorderingSaving = true
        initial.hasLoadedDistricts = true
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }

        await store.send(.reorderReceived(.success([]))) {
            $0.isReorderingSaving = false
            $0.isReordering = false
            $0.draftDistricts = nil
        }
        await store.finish()
    }
    @Test("並べ替え中の検索入力は消去され、通常の検索入力のみ保持する")
    @MainActor
    func searchBindingIsIgnoredDuringReordering() async {
        let (festival, appState, _, _) = fixtures()
        var initial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )
        initial.isReordering = true
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }

        await store.send(.binding(.set(\.searchText, "Bravo")))
        #expect(store.state.searchText.isEmpty)
        await store.send(.binding(.set(\.isReordering, false))) {
            $0.isReordering = false
        }
        await store.send(.binding(.set(\.searchText, "Alpha"))) {
            $0.searchText = "Alpha"
        }
        #expect(store.state.filteredDistricts.map(\.id) == ["a"])
        await store.finish()
    }

    @Test("ドラフトがない移動要求は実データを変更しない")
    @MainActor
    func movementWithoutDraftDoesNothing() async {
        let (festival, appState, _, _) = fixtures()
        let store = TestStore(
            initialState: HeadquarterDistrictListFeature.State(
                festival, appState: Shared(value: Optional(appState))
            )
        ) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        await store.send(.districtMoved(from: IndexSet(integer: 0), to: 1))
        #expect(store.state.draftDistricts == nil)
        #expect(store.state.districts.map(\.order) == [2, 1])
        await store.finish()
    }

    @Test("地区の取得成功では読み込みフラグを消して詳細画面へ遷移する")
    @MainActor
    func selectedDistrictSuccessOpensDetail() async {
        let (festival, appState, a, _) = fixtures()
        var initial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )
        initial.loadingDistrictID = a.id
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.selectedReceived(.success(a)))
        #expect(store.state.loadingDistrictID == nil)
        #expect(store.state.destination?.detail?.district.id == a.id)
        await store.finish()
    }

    @Test("並べ替えと一括出力のエラーは処理中の状態を解除する")
    @MainActor
    func reorderAndExportFailureClearFlags() async {
        let (festival, appState, a, b) = fixtures()
        let error = AppError.be(.network("service unavailable"))
        var initial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )
        initial.isReordering = true
        initial.draftDistricts = [b, a]
        initial.isReorderingSaving = true
        initial.isExportLoading = true

        let store = TestStore(initialState: initial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        await store.send(.reorderReceived(.failure(error))) {
            $0.isReorderingSaving = false
            $0.isExportLoading = false
            $0.alert = AlertFeature.error(error.message)
        }
        #expect(store.state.isReordering)
        #expect(!store.state.isLoading)
        await store.finish()

        var exportInitial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )
        exportInitial.isExportLoading = true
        let exportStore = TestStore(initialState: exportInitial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        await exportStore.send(.batchExportReceived(.failure(error))) {
            $0.isExportLoading = false
            $0.alert = AlertFeature.error(error.message)
        }
        await exportStore.finish()
    }

    @Test("空のPDF出力結果も成功として完了しフォルダを構成する")
    @MainActor
    func emptyBatchExportProducesFolder() async {
        let (festival, appState, _, _) = fixtures()
        var initial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )
        initial.isExportLoading = true
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off
        await store.send(.batchExportReceived(.success([])))
        #expect(!store.state.isExportLoading)
        #expect(store.state.folder != nil)
        await store.finish()
    }

    @Test("地区順序変更は差分となった地区だけSaveDistrictUseCaseに順番どおり渡す")
    @MainActor
    func savesChangedDistrictOrders() async {
        let (festival, appState, a, b) = fixtures()
        var movedA = a
        movedA.order = 2
        var movedB = b
        movedB.order = 1
        var state = HeadquarterDistrictListFeature.State(
            festival, appState: Shared<AppState?>(value: appState)
        )
        state.hasLoadedDistricts = true
        state.isReordering = true
        state.draftDistricts = [movedB, movedA]
        let spy = ListSaveDistrictSpy()
        let store = TestStore(initialState: state) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[SaveDistrictUseCaseKey.self] = spy
        }

        await store.send(.reorderTapped) {
            $0.isReorderingSaving = true
        }
        await store.receive(.reorderReceived(.success([movedB, movedA]))) {
            $0.isReorderingSaving = false
            $0.isReordering = false
            $0.draftDistricts = nil
            $0.districts = [movedB, movedA]
        }
        #expect(await spy.ids == ["b", "a"])
        #expect(!store.state.isLoading)
        await store.finish()
    }

    @Test("並べ替え保存途中で失敗したらエラーを表示しドラフトを維持する")
    @MainActor
    func reorderFailurePreservesDraftForRetry() async {
        let (festival, appState, a, b) = fixtures()
        var movedA = a
        movedA.order = 2
        var movedB = b
        movedB.order = 1
        var state = HeadquarterDistrictListFeature.State(
            festival, appState: Shared<AppState?>(value: appState)
        )
        state.isReordering = true
        state.draftDistricts = [movedB, movedA]
        let error = AppError.be(.network("offline"))
        let spy = ListSaveDistrictSpy(error: error)
        let store = TestStore(initialState: state) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[SaveDistrictUseCaseKey.self] = spy
        }

        await store.send(.reorderTapped) {
            $0.isReorderingSaving = true
        }
        await store.receive(.reorderReceived(.failure(error))) {
            $0.isReorderingSaving = false
            $0.alert = AlertFeature.error(error.message)
        }
        #expect(store.state.isReordering)
        #expect(store.state.draftDistricts == [movedB, movedA])
        #expect(await spy.ids == ["b"])
        await store.finish()
    }

    @Test("地区タップで指定地区の初期読込をUseCaseへ依頼し詳細画面へ遷移する")
    @MainActor
    func selectedDistrictInvokesLoadUseCase() async {
        let (festival, appState, a, _) = fixtures()
        let spy = DistrictLoadSpy(
            response: LaunchDistrictPack(
                performances: [], routes: [], points: [], passages: [], currentRouteId: nil
            ))
        let store = TestStore(
            initialState: HeadquarterDistrictListFeature.State(
                festival, appState: Shared<AppState?>(value: appState)
            )
        ) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[LoadDistrictStateUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        await store.send(.selected(a))
        await store.receive(.selectedReceived(.success(a)))
        #expect(store.state.loadingDistrictID == nil)
        #expect(store.state.destination?.detail?.district.id == a.id)
        await store.finish()
    }

    @Test("非参加町を選択しても運行データを取得せず基本設定を開く")
    @MainActor
    func selectingInactiveDistrictSkipsOperationalLoad() async {
        let (festival, _, _, _) = fixtures()
        let appState = AppStateFixture.state(districts: [], selectedDistrictId: nil)
        var inactive = AppStateFixture.district(id: "inactive")
        inactive.isActive = false
        var initial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )
        initial.districts = [inactive]
        initial.hasLoadedDistricts = true
        let spy = DistrictLoadSpy(
            response: LaunchDistrictPack(
                performances: [], routes: [], points: [], passages: [], currentRouteId: nil
            ))
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[LoadDistrictStateUseCaseKey.self] = spy
        }

        await store.send(.selected(inactive)) {
            $0.destination = .detail(.init(inactive, appState: Shared(value: Optional(appState))))
        }
        #expect(!store.state.isLoading)
        #expect(await spy.receivedDistrictIDs().isEmpty)
        await store.finish()
    }

    @Test("作成・保存・再発行の結果で管理用全町一覧を更新する")
    @MainActor
    func childResultsUpdateManagementDistricts() async {
        let (festival, appState, a, _) = fixtures()
        let created = AppStateFixture.district(id: "created", name: "Created")
        let createdPack = DistrictPack(district: created, performances: [])
        var createInitial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )
        createInitial.hasLoadedDistricts = true
        createInitial.destination = .create(.init(festivalId: festival.id))
        let createStore = TestStore(initialState: createInitial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        createStore.exhaustivity = .off

        await createStore.send(.destination(.presented(.create(.createReceived(.success(createdPack))))))
        #expect(createStore.state.districts.contains(created))
        await createStore.finish()

        let detailAppState = AppStateFixture.state(districts: [a], selectedDistrictId: a.id)
        let detailState = HeadquarterDistrictDetailFeature.State(
            a, appState: Shared(value: Optional(detailAppState))
        )
        var updateInitial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(detailAppState))
        )
        updateInitial.destination = .detail(detailState)
        let updateStore = TestStore(initialState: updateInitial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        updateStore.exhaustivity = .off
        await updateStore.send(.destination(.presented(.detail(.updateReceived(.success(a))))))
        #expect(updateStore.state.districts.contains(a))
        await updateStore.finish()

        var reissued = AppStateFixture.district(id: "inactive")
        reissued.isActive = false
        let reissuePack = DistrictPack(district: reissued, performances: [])
        var reissueDetailState = HeadquarterDistrictDetailFeature.State(
            reissued,
            appState: Shared(
                value: Optional(
                    AppStateFixture.state(
                        districts: [], selectedDistrictId: nil
                    )))
        )
        reissueDetailState.destination = .reissue(.init(districtId: reissued.id))
        var reissueInitial = HeadquarterDistrictListFeature.State(
            festival, appState: Shared(value: Optional(appState))
        )
        reissueInitial.destination = .detail(reissueDetailState)
        let reissueStore = TestStore(initialState: reissueInitial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        reissueStore.exhaustivity = .off
        await reissueStore.send(
            .destination(
                .presented(
                    .detail(
                        .destination(
                            .presented(
                                .reissue(.reissueReceived(.success(reissuePack)))
                            ))))))
        #expect(reissueStore.state.districts.contains(reissued))
        await reissueStore.finish()
    }

    @Test("地区の読込失敗は選択したIDを記録しローディングを止めて理由を表示する")
    @MainActor
    func selectingDistrictPropagatesLoadFailure() async {
        let (festival, appState, district, _) = fixtures()
        let error = AppError.be(.network("offline"))
        let spy = FailingListDistrictLoadSpy(error: error)
        let store = TestStore(
            initialState: HeadquarterDistrictListFeature.State(
                festival, appState: Shared<AppState?>(value: appState)
            )
        ) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[LoadDistrictStateUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        await store.send(.selected(district))
        await store.receive(.selectedReceived(.failure(error)))
        #expect(await spy.districtIDs == [district.id])
        #expect(store.state.loadingDistrictID == nil)
        #expect(store.state.destination == nil)
        #expect(store.state.alert == .error(error.message))
        await store.finish()
    }

    @Test("登録された地区が0件なら一括出力は空のフォルダとして完了する")
    @MainActor
    func noDistrictsExportDoesNotInvokeNetworkOrRenderer() async {
        let empty = AppStateFixture.state(districts: [], selectedDistrictId: nil)
        var initial = HeadquarterDistrictListFeature.State(
            AppStateFixture.festival(), appState: Shared(value: Optional(empty))
        )
        var inactive = AppStateFixture.district(id: "inactive")
        inactive.isActive = false
        initial.districts = [inactive]
        initial.hasLoadedDistricts = true
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.batchExportTapped)
        #expect(store.state.isExportLoading)
        await store.receive(.batchExportReceived(.success([])))
        #expect(!store.state.isExportLoading)
        #expect(store.state.folder != nil)
        await store.finish()
    }

    @Test("地区が0件の行動表出力もネットワークへアクセスせず空で完了する")
    @MainActor
    func noDistrictsTableExportCompletes() async {
        let empty = AppStateFixture.state(districts: [], selectedDistrictId: nil)
        var initial = HeadquarterDistrictListFeature.State(
            AppStateFixture.festival(), appState: Shared(value: Optional(empty))
        )
        var inactive = AppStateFixture.district(id: "inactive")
        inactive.isActive = false
        initial.districts = [inactive]
        initial.hasLoadedDistricts = true
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictListFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.tableExportTapped)
        await store.receive(.batchExportReceived(.success([])))
        #expect(!store.state.isExportLoading)
        #expect(store.state.folder != nil)
        await store.finish()
    }

}

private actor ListSaveDistrictSpy: SaveDistrictUseCaseProtocol {
    private(set) var ids: [District.ID] = []
    let error: AppError?

    init(error: AppError? = nil) { self.error = error }

    func callAsFunction(district: District, appState: Shared<AppState?>) async throws -> District {
        ids.append(district.id)
        if let error { throw error }
        return district
    }
}

private actor FailingListDistrictLoadSpy: LoadDistrictStateUseCaseProtocol {
    private(set) var districtIDs: [District.ID] = []
    let error: AppError

    init(error: AppError) { self.error = error }

    func callAsFunction(
        districtId: District.ID, periodId: Period.ID?,
        appState: Shared<AppState?>
    ) async throws -> DistrictStateLoadResult {
        districtIDs.append(districtId)
        throw error
    }
}
