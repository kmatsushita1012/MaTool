import ComposableArchitecture
import Foundation
import Shared
import Testing
@testable import iOSApp

struct HeadquarterDistrictDetailFeatureTests {
    @Test("閉じる操作は親画面のdismissを呼ぶ")
    @MainActor
    func closeTappedDismissesFeature() async {
        var dismissCount = 0
        let store = TestStore(initialState: makeState()) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.dismiss = DismissEffect { dismissCount += 1 }
        }

        await store.send(.closeTapped)
        #expect(dismissCount == 1)
        await store.finish()
    }

    @Test("町の再発行画面や警告を閉じても未保存の経路ドラフトと編集中の地区を保持する")
    @MainActor
    func childDismissalsPreserveUnsavedDistrictAndRouteDraft() async {
        let district = AppStateFixture.district()
        let appState = Shared<AppState?>(value: AppStateFixture.state())
        let route = AppStateFixture.route()
        var initial = HeadquarterDistrictDetailFeature.State(district, appState: appState)
        initial.district.name = "編集中の町"
        initial.routeDrafts[route.id] = RouteDraft(route: route, points: [], passages: [])
        initial.destination = .reissue(.init(districtId: district.id, appState: appState))
        initial.alert = .error("通信エラー")
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.destination(.dismiss))
        #expect(store.state.destination == nil)
        #expect(store.state.routeDrafts[route.id]?.route.id == route.id)
        #expect(store.state.district.name == "編集中の町")
        await store.send(.alert(.dismiss))
        #expect(store.state.alert == nil)
        #expect(store.state.routeDrafts[route.id]?.route.id == route.id)
        await store.finish()
    }

    @Test("地区名の編集Bindingは下書きだけを更新し、保存前のAppStateには反映しない")
    @MainActor
    func editingDistrictNameUpdatesOnlyDraft() async {
        let initial = makeState()
        let original = initial.district.name
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
        }

        await store.send(.binding(.set(\.district.name, "編集中の新しい地区名"))) {
            $0.district.name = "編集中の新しい地区名"
        }
        #expect(store.state.district.name != original)
        #expect(store.state.isSaving == false)
        await store.finish()
    }

    @Test("表示順は0から始まる永続値を1から始まる入力値へ変換する")
    func displayedOrderClampsInvalidInput() {
        var district = AppStateFixture.district()
        district.order = 4
        var state = HeadquarterDistrictDetailFeature.State(
            district, appState: Shared<AppState?>(value: AppStateFixture.state())
        )
        #expect(state.displayedOrder == 5)
        state.displayedOrder = 1
        #expect(state.district.order == 0)
        state.displayedOrder = -20
        #expect(state.district.order == 0)
        state.displayedOrder = 15
        #expect(state.district.order == 14)
    }

    @Test("PDFの種類に応じてローディングフラグを個別に切り替える")
    func exportIndicatorsMatchExportKind() {
        var state = makeState()
        #expect(!state.isExportLoading)
        state.activeExportKind = .submission
        #expect(state.isExportLoading)
        #expect(state.isSubmissionExportLoading)
        #expect(!state.isTableExportLoading)
        state.activeExportKind = .table
        #expect(state.isExportLoading)
        #expect(state.isTableExportLoading)
        #expect(!state.isSubmissionExportLoading)
        state.activeExportKind = nil
        #expect(!state.isExportLoading)
    }

    @Test("運行Sectionの表示は編集下書きでなく保存済み参加状態に従う")
    func operationAvailabilityUsesSavedParticipationState() {
        let active = AppStateFixture.district()
        var state = HeadquarterDistrictDetailFeature.State(
            active, appState: Shared(value: Optional(AppStateFixture.state()))
        )
        state.isEditable = true
        state.district.isActive = false
        #expect(state.canManageOperations)

        var inactive = AppStateFixture.district()
        inactive.isActive = false
        state = HeadquarterDistrictDetailFeature.State(
            inactive,
            appState: Shared(value: Optional(AppStateFixture.state(districts: [], selectedDistrictId: nil)))
        )
        state.isEditable = true
        state.district.isActive = true
        #expect(!state.canManageOperations)
    }

    @Test("非参加町では運行・出力操作を開始しない")
    @MainActor
    func inactiveDistrictIgnoresOperationalActions() async {
        var inactive = AppStateFixture.district()
        inactive.isActive = false
        var initial = HeadquarterDistrictDetailFeature.State(
            inactive,
            appState: Shared(value: Optional(AppStateFixture.state(districts: [], selectedDistrictId: nil)))
        )
        let route = AppStateFixture.route()
        initial.routeDrafts[route.id] = RouteDraft(route: route, points: [], passages: [])
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.routeSelected(.init(period: AppStateFixture.period(), route: route)))
        await store.send(.batchExportTapped)
        await store.send(.tableExportTapped)
        await store.send(.resetDraftsTapped)

        #expect(!store.state.isLoading)
        #expect(!store.state.isExportLoading)
        #expect(store.state.routeDrafts[route.id] != nil)
        await store.finish()
    }

    @Test("再参加の保存後は既存UseCaseで運行状態を読み込む")
    @MainActor
    func reactivationLoadsOperationalState() async {
        let district = AppStateFixture.district()
        let loadSpy = DistrictLoadSpy(
            response: LaunchDistrictPack(
                performances: [], routes: [], points: [], passages: [], currentRouteId: nil
            ))
        var initial = HeadquarterDistrictDetailFeature.State(
            district,
            appState: Shared(
                value: Optional(
                    AppStateFixture.state(
                        districts: [district], selectedDistrictId: nil
                    )))
        )
        initial.isEditable = true
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[LoadDistrictStateUseCaseKey.self] = loadSpy
        }

        await store.send(.updateReceived(.success(district))) {
            $0.isLoading = true
            $0.isSaving = false
            $0.district = district
            $0.isEditable = false
        }
        await store.receive(.districtStateLoadReceived(.success)) {
            $0.isLoading = false
        }
        #expect(await loadSpy.receivedDistrictIDs() == [district.id])
        await store.finish()
    }

    @Test("非参加化の保存後に経路ドラフトを破棄し再参加時に復活させない")
    @MainActor
    func deactivationDiscardsRouteDraftsBeforeReactivation() async {
        let district = AppStateFixture.district()
        let appState = Shared<AppState?>(
            value: Optional(
                AppStateFixture.state(
                    districts: [district], selectedDistrictId: nil
                )))
        let route = AppStateFixture.route()
        var initial = HeadquarterDistrictDetailFeature.State(district, appState: appState)
        initial.routeDrafts[route.id] = RouteDraft(route: route, points: [], passages: [])
        initial.isEditable = true
        initial.isLoading = true
        initial.isSaving = true
        let loadSpy = DistrictLoadSpy(
            response: LaunchDistrictPack(
                performances: [], routes: [], points: [], passages: [], currentRouteId: nil
            ))
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[LoadDistrictStateUseCaseKey.self] = loadSpy
        }

        var inactive = district
        inactive.isActive = false
        await store.send(.updateReceived(.success(inactive))) {
            $0.routeDrafts = [:]
            $0.isLoading = false
            $0.isSaving = false
            $0.district = inactive
            $0.isEditable = false
        }
        #expect(store.state.routeDrafts.isEmpty)

        await store.send(.updateReceived(.success(district))) {
            $0.isLoading = true
            $0.isSaving = false
            $0.district = district
            $0.isEditable = false
        }
        await store.receive(.districtStateLoadReceived(.success)) {
            $0.isLoading = false
        }
        #expect(store.state.routeDrafts.isEmpty)
        #expect(await loadSpy.receivedDistrictIDs() == [district.id])
        await store.finish()
    }

    @Test("編集開始はAppStateから地区の最新値を読み込み編集可能にする")
    @MainActor
    func editTappedRefreshesDistrict() async {
        var oldDistrict = AppStateFixture.district()
        oldDistrict.name = "old"
        let store = TestStore(
            initialState: HeadquarterDistrictDetailFeature.State(
                oldDistrict, appState: Shared<AppState?>(value: AppStateFixture.state())
            )
        ) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off
        await store.send(.editTapped)
        #expect(store.state.isEditable)
        #expect(store.state.district.name != "old")
        await store.finish()
    }

    @Test("再発行ボタンは現在の地区IDを渡して専用画面に遷移する")
    @MainActor
    func reissueTappedKeepsDistrictIdentity() async {
        let store = TestStore(initialState: makeState()) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off
        await store.send(.reissueTapped)
        #expect(store.state.destination?.reissue?.districtId == AppStateFixture.district().id)
        await store.finish()
    }

    @Test("空の編集ドラフトを破棄しても状態は変わらない")
    @MainActor
    func resetEmptyDraftsIsNoop() async {
        let store = TestStore(initialState: makeState()) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        await store.send(.resetDraftsTapped)
        #expect(store.state.routeDrafts.isEmpty)
        await store.finish()
    }

    @Test("地区更新成功後は変更結果を取り込み編集モードと保存状態を終了する")
    @MainActor
    func successfulUpdateStoresServerDistrict() async {
        var state = makeState()
        state.isEditable = true
        state.isLoading = true
        state.isSaving = true
        let store = TestStore(initialState: state) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        var updated = AppStateFixture.district()
        updated.name = "updated by server"

        await store.send(.updateReceived(.success(updated))) {
            $0.isLoading = false
            $0.isSaving = false
            $0.district = updated
            $0.isEditable = false
        }
        #expect(store.state.district.name == "updated by server")
        await store.finish()
    }

    @Test("経路が見つからない場合はローディングのみ解除して遷移しない")
    @MainActor
    func missingRouteResultDoesNotNavigate() async {
        var state = makeState()
        state.isLoading = true
        let store = TestStore(initialState: state) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        await store.send(.routeReceived(.success(nil))) {
            $0.isLoading = false
        }
        #expect(store.state.destination == nil)
        await store.finish()
    }

    @Test("PDF生成完了時は共有URLを格納し出力中フラグを消す")
    @MainActor
    func successfulExportProducesShareableURL() async {
        var state = makeState()
        state.activeExportKind = .table
        let store = TestStore(initialState: state) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        let url = URL(fileURLWithPath: "/tmp/export.pdf")
        await store.send(.batchExportReceived(.success(url))) {
            $0.activeExportKind = nil
            $0.url = url
        }
        #expect(!store.state.isExportLoading)
        await store.finish()
    }

    @Test("日程表PDFの出力処理を最後まで実行して共有URLを保存する")
    @MainActor
    func tableExportCompletesAndStoresURL() async {
        let store = TestStore(initialState: makeState()) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        let expectedURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(store.state.district.pdfFileName(suffix: "_行動表"))

        await store.send(.tableExportTapped) {
            $0.activeExportKind = .table
        }
        await store.receive(.batchExportReceived(.success(expectedURL))) {
            $0.activeExportKind = nil
            $0.url = expectedURL
        }
        #expect(!store.state.isExportLoading)
        #expect(store.state.url == expectedURL)
        try? FileManager.default.removeItem(at: expectedURL)
        await store.finish()
    }

    @Test("保存・経路読込・PDF出力の失敗は同じ方法で状態を解除し理由を表示する")
    @MainActor
    func failuresClearAllBusyFlags() async {
        for kind in 0..<3 {
            let error = AppError.be(.network("offline"))
            var state = makeState()
            state.isLoading = true
            state.isSaving = true
            state.activeExportKind = .submission
            let store = TestStore(initialState: state) {
                HeadquarterDistrictDetailFeature()
            } withDependencies: {
                $0.installTestSpies()
            }
            let action: HeadquarterDistrictDetailFeature.Action
            switch kind {
            case 0: action = .updateReceived(.failure(error))
            case 1: action = .routeReceived(.failure(error))
            default: action = .batchExportReceived(.failure(error))
            }
            await store.send(action) {
                $0.isLoading = false
                $0.isSaving = false
                $0.activeExportKind = nil
                $0.alert = AlertFeature.error(error.message)
            }
            #expect(!store.state.isLoading)
            #expect(!store.state.isExportLoading)
            await store.finish()
        }
    }

    @Test("編集済み地区の保存はUseCaseを1回だけ呼び、成功応答で編集を終了する")
    @MainActor
    func saveEditedDistrictInvokesUseCase() async {
        let updated = AppStateFixture.district(name: "saved")
        let spy = DetailSaveDistrictSpy(updated: updated)
        var initial = makeState()
        initial.isEditable = true
        initial.district.name = "draft"
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[SaveDistrictUseCaseKey.self] = spy
        }

        await store.send(.editTapped) {
            $0.isLoading = true
            $0.isSaving = true
        }
        await store.receive(.updateReceived(.success(updated))) {
            $0.isLoading = false
            $0.isSaving = false
            $0.district = updated
            $0.isEditable = false
        }
        #expect(await spy.savedNames == ["draft"])
        await store.finish()
    }

    @Test("既存の経路を選択するとRouteIDをUseCaseに渡し編集用ドラフトを開く")
    @MainActor
    func selectedRouteLoadsPackAndOpensPreview() async {
        let route = AppStateFixture.route()
        let pack = RoutePack(route: route, points: [], passages: [])
        let spy = DetailRouteLoadSpy(pack: pack)
        let store = TestStore(initialState: makeState()) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[LoadRouteStateUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        await store.send(.routeSelected(.init(period: AppStateFixture.period(), route: route)))
        await store.receive(.routeReceived(.success(pack)))
        #expect(store.state.destination?.route?.route.id == route.id)
        #expect(store.state.destination?.route?.mode == .preview)
        #expect(await spy.ids == [route.id])
        await store.finish()
    }

    @Test("経路未作成の期間を選択してもUseCaseを呼び出さない")
    @MainActor
    func emptyRouteSelectionIsNoop() async {
        let spy = DetailRouteLoadSpy(pack: nil)
        let store = TestStore(initialState: makeState()) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[LoadRouteStateUseCaseKey.self] = spy
        }
        await store.send(.routeSelected(.init(period: AppStateFixture.period(), route: nil)))
        #expect(store.state.destination == nil)
        #expect(await spy.ids.isEmpty)
        await store.finish()
    }

    @Test("ローカルに修正済み経路があれば再読込せずそのドラフトを表示する")
    @MainActor
    func cachedRouteDraftOpensWithoutNetwork() async {
        let route = AppStateFixture.route()
        let spy = DetailRouteLoadSpy(pack: nil)
        var state = makeState()
        state.routeDrafts[route.id] = RouteDraft(route: route, points: [], passages: [])
        let store = TestStore(initialState: state) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[LoadRouteStateUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        await store.send(.routeSelected(.init(period: AppStateFixture.period(), route: route)))
        #expect(store.state.destination?.route?.mode == .preview)
        #expect(await spy.ids.isEmpty)
        await store.finish()
    }

    @Test("経路ドラフトの破棄ボタンで未保存の差分だけを初期化する")
    @MainActor
    func resetDraftsRemovesOnlyLocalRouteChanges() async {
        let route = AppStateFixture.route()
        var initial = makeState()
        initial.routeDrafts[route.id] = RouteDraft(route: route, points: [], passages: [])
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        await store.send(.resetDraftsTapped) {
            $0.routeDrafts = [:]
        }
        #expect(store.state.district.id == "district")
        await store.finish()
    }

    @Test("経路プレビュー内の修正完了で未保存のRouteと点・通過町をドラフトに保持する")
    @MainActor
    func routeModificationStoresDraftWithoutSavingToServer() async throws {
        let route = AppStateFixture.route()
        let point = Point(
            id: "point-1", routeId: route.id,
            coordinate: Coordinate(latitude: 35.1, longitude: 139.1)
        )
        let passage = RoutePassage(
            id: "passage-1", routeId: route.id, districtId: "district", order: 0
        )
        let inactivePassage = RoutePassage(
            id: "inactive-passage", routeId: route.id,
            districtId: "inactive-district", memo: "非参加町", order: 1
        )
        let memoPassage = RoutePassage(
            id: "memo-passage", routeId: route.id, memo: "自由入力", order: 2
        )
        let draft = RouteDraft(
            route: route, points: [point], passages: [passage, inactivePassage, memoPassage]
        )
        let appState = Shared<AppState?>(value: AppStateFixture.state())
        var initial = HeadquarterDistrictDetailFeature.State(
            AppStateFixture.district(), appState: appState
        )
        initial.destination = .route(
            try RouteEditFeature.State(
                mode: .preview, draft: draft, appState: appState
            ))
        #expect(initial.destination?.route?.passages.map(\.id) == ["passage-1", "memo-passage"])
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.destination(.presented(.route(.modified(.success)))))
        let savedDraft = try #require(store.state.routeDrafts[route.id])
        #expect(savedDraft.route.id == route.id)
        #expect(savedDraft.points.map(\.id) == ["point-1"])
        #expect(savedDraft.passages.map(\.id) == ["passage-1", "memo-passage"])
        await store.finish()
    }

    @Test("経路一覧は未保存のドラフトで対象Routeだけを上書きし他のRouteを維持する")
    func routeListUsesUnsavedDraftOverrides() {
        let original = AppStateFixture.route(description: "server")
        let another = AppStateFixture.route(id: "another", periodId: "second-period", description: "other")
        let appState = Shared<AppState?>(
            value: AppStateFixture.state(
                periods: [AppStateFixture.period(), AppStateFixture.period(id: "second-period", day: 4)],
                routes: [original, another]
            ))
        var state = HeadquarterDistrictDetailFeature.State(
            AppStateFixture.district(), appState: appState
        )
        var edited = original
        edited.description = "draft"
        state.routeDrafts[original.id] = RouteDraft(
            route: edited, points: [], passages: []
        )

        let slots = state.routes
        #expect(
            slots.contains {
                $0.route?.id == original.id && $0.route?.description == "draft"
            })
        #expect(
            slots.contains {
                $0.route?.id == another.id && $0.route?.description == "other"
            })
    }

    @Test("地区保存のUseCaseが失敗すると編集中状態とドラフトを維持したまま理由を表示する")
    @MainActor
    func failedEditSaveKeepsDistrictDraft() async {
        let error = AppError.be(.network("offline"))
        let spy = FailingDetailSaveDistrictSpy(error: error)
        var initial = makeState()
        initial.isEditable = true
        initial.district.name = "unsaved name"
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[SaveDistrictUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        await store.send(.editTapped)
        await store.receive(.updateReceived(.failure(error)))
        #expect(await spy.names == ["unsaved name"])
        #expect(store.state.district.name == "unsaved name")
        #expect(store.state.isEditable)
        #expect(!store.state.isSaving)
        #expect(store.state.alert == .error(error.message))
        await store.finish()
    }

    @Test("削除された期間に属する経路パックは画面を開かず取得エラーを表示する")
    @MainActor
    func obsoletePeriodRouteCannotBePreviewed() async {
        let route = AppStateFixture.route(periodId: "obsolete-period")
        let pack = RoutePack(route: route, points: [], passages: [])
        var initial = makeState()
        initial.isLoading = true
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        store.exhaustivity = .off

        await store.send(.routeReceived(.success(pack)))
        #expect(!store.state.isLoading)
        #expect(store.state.destination == nil)
        #expect(store.state.alert != nil)
        await store.finish()
    }

    @Test("セッションが失われていても地区の編集中テキストは保持する")
    @MainActor
    func editWithoutSessionKeepsText() async {
        let district = AppStateFixture.district(name: "offline-name")
        let state = HeadquarterDistrictDetailFeature.State(
            district, appState: Shared(value: nil)
        )
        let store = TestStore(initialState: state) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        await store.send(.editTapped) { $0.isEditable = true }
        #expect(store.state.district.name == "offline-name")
        await store.finish()
    }

    @Test("編集済み経路でも期間が削除されていればプレビューを開かず再取得も行わない")
    @MainActor
    func cachedDraftWithRemovedPeriodDoesNotOpenPreview() async {
        let route = AppStateFixture.route(periodId: "obsolete-period")
        let load = DetailRouteLoadSpy(pack: nil)
        var initial = makeState()
        initial.routeDrafts[route.id] = RouteDraft(route: route, points: [], passages: [])
        let store = TestStore(initialState: initial) {
            HeadquarterDistrictDetailFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[LoadRouteStateUseCaseKey.self] = load
        }
        store.exhaustivity = .off

        await store.send(
            .routeSelected(
                .init(
                    period: AppStateFixture.period(), route: route
                )))
        #expect(store.state.destination == nil)
        #expect(!store.state.isLoading)
        #expect(await load.ids.isEmpty)
        #expect(store.state.routeDrafts[route.id] != nil)
        await store.finish()
    }

    @Test("祭典状態がなくても経路一覧は空として扱い地区の下書きを保持する")
    func absentSessionShowsEmptySlotsWithoutLosingDraft() {
        let district = AppStateFixture.district(name: "unsaved district")
        var state = HeadquarterDistrictDetailFeature.State(
            district, appState: Shared(value: nil)
        )
        let route = AppStateFixture.route()
        state.routeDrafts[route.id] = RouteDraft(route: route, points: [], passages: [])

        #expect(state.routes.isEmpty)
        #expect(state.district.name == "unsaved district")
        #expect(state.routeDrafts[route.id]?.route.id == route.id)
    }
    private func makeState() -> HeadquarterDistrictDetailFeature.State {
        HeadquarterDistrictDetailFeature.State(
            AppStateFixture.district(),
            appState: Shared<AppState?>(value: AppStateFixture.state())
        )
    }
}

private actor DetailSaveDistrictSpy: SaveDistrictUseCaseProtocol {
    private(set) var savedNames: [String] = []
    let updated: District

    init(updated: District) { self.updated = updated }

    func callAsFunction(district: District, appState: Shared<AppState?>) async throws -> District {
        savedNames.append(district.name)
        return updated
    }
}

private actor DetailRouteLoadSpy: LoadRouteStateUseCaseProtocol {
    private(set) var ids: [Route.ID] = []
    let pack: RoutePack?

    init(pack: RoutePack?) { self.pack = pack }

    func callAsFunction(routeId: Route.ID, appState: Shared<AppState?>) async throws -> RoutePack? {
        ids.append(routeId)
        return pack
    }
}

private actor FailingDetailSaveDistrictSpy: SaveDistrictUseCaseProtocol {
    private(set) var names: [String] = []
    let error: AppError

    init(error: AppError) { self.error = error }

    func callAsFunction(district: District, appState: Shared<AppState?>) async throws -> District {
        names.append(district.name)
        throw error
    }
}
