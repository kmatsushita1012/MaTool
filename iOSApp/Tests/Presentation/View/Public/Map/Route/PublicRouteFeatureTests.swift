import Clocks
import ComposableArchitecture
import Dependencies
import Foundation
import MapKit
import Shared
import Testing
@testable import iOSApp

struct PublicRouteFeatureTests {
    @Test("経路地図の操作で更新されたShared表示領域を次の描画にも引き継ぐ")
    @MainActor
    func mapRegionBindingPersistsUserViewport() async {
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 34.3, longitude: 138.4),
            span: MKCoordinateSpan(latitudeDelta: 0.04, longitudeDelta: 0.04)
        )
        let store = TestStore(initialState: makeState()) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
        }
        store.exhaustivity = .off

        await store.send(.binding(.set(\.mapRegion, region)))
        #expect(store.state.mapRegion.center.latitude == 34.3)
        #expect(store.state.mapRegion.center.longitude == 138.4)
        await store.finish()
    }

    @Test("再生状態の判定は開始とシークのみ再生中とみなす")
    func replayRunningState() {
        #expect(PublicRouteFeature.Replay.start.isRunning)
        #expect(PublicRouteFeature.Replay.seek(0.25).isRunning)
        #expect(!PublicRouteFeature.Replay.stop.isRunning)
        #expect(!PublicRouteFeature.Replay.initial(nil).isRunning)
        #expect(!PublicRouteFeature.Replay.initial("route").isRunning)
        #expect(!PublicRouteFeature.Replay.ready("route").isRunning)
    }

    @Test("再生・停止・シーク操作は再生状態に応じて正しく遷移する")
    @MainActor
    func playbackActionsRespectCurrentState() async {
        let routePoint = point(id: "point", routeId: "route")
        let store = TestStore(
            initialState: makeState(
                routeId: "route", points: [routePoint], appStateRouteId: "route"
            )
        ) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
        }
        store.exhaustivity = .off

        await store.send(.didSeek(0.5))
        #expect(store.state.replay == .initial("route"))
        await store.send(.replayTapped)
        #expect(store.state.replay == .start)
        await store.send(.didSeek(0.5))
        #expect(store.state.replay == .seek(0.5))
        await store.send(.replayTapped)
        #expect(store.state.replay == .ready("route"))
        #expect(store.state.isReplayEnable)
        await store.send(.didSeek(0.1))
        #expect(store.state.replay == .ready("route"))
        await store.send(.replayTapped)
        #expect(store.state.replay == .start)
        await store.send(.replayEnded)
        #expect(store.state.replay == .ready("route"))
        await store.finish()
    }

    @Test("再生には選択中経路の取得完了とPointが必要")
    func replayRequiresLoadedRouteAndPoints() {
        let route = AppStateFixture.route()
        let routePoint = point(id: "point", routeId: route.id)
        var loading = makeState(
            routeId: route.id,
            routes: [route],
            points: [routePoint],
            appStateRouteId: route.id
        )
        loading.isRouteLoading = true
        let loaded = makeState(
            routeId: route.id,
            routes: [route],
            points: [routePoint],
            appStateRouteId: route.id
        )
        let empty = makeState(
            routeId: route.id,
            routes: [route],
            appStateRouteId: route.id
        )

        #expect(!loading.isReplayEnable)
        #expect(loaded.isReplayEnable)
        #expect(!empty.isReplayEnable)
    }

    @Test("選択中の経路と異なる取得結果は現在の選択を上書きしない")
    @MainActor
    func staleRouteResultIsIgnored() async {
        var state = makeState(routeId: "route")
        state.isRouteLoading = true
        let store = TestStore(initialState: state) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
        }
        let pack = RoutePack(
            route: AppStateFixture.route(id: "another-route"),
            points: [], passages: []
        )

        await store.send(.routeLoaded(routeId: "another-route", requestGeneration: 0, result: .success(pack)))
        #expect(store.state.selectedRouteId == "route")
        #expect(store.state.isRouteLoading)
        #expect(!store.state.isReplayEnable)
        await store.finish()
    }

    @Test("読み込み成功でも経路が存在しなければ読み込み状態だけを解除する")
    @MainActor
    func missingRouteResultDoesNotResetSelection() async {
        var state = makeState(routeId: "route")
        state.isRouteLoading = true
        let store = TestStore(initialState: state) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
        }

        await store.send(.routeLoaded(routeId: "route", requestGeneration: 0, result: .success(nil))) {
            $0.isRouteLoading = false
            $0.replay = .stop
        }
        #expect(store.state.selectedRouteId == "route")
        #expect(!store.state.isReplayEnable)
        await store.finish()
    }

    @Test("経路・位置配信が無い地区には表示可能なコンテンツが無い")
    func emptyDistrictHasNoContent() {
        let state = makeState(routeId: nil, routes: [])
        #expect(!state.hasDisplayableContent)
        #expect(state.points.isEmpty)
        #expect(state.others.isEmpty)
        #expect(!state.isReplayEnable)
    }

    @Test("ルート非配信の町を開いたら位置配信と混同せず配信停止の通知を表示する")
    @MainActor
    func onAppearShowsNoRouteNotice() async {
        let store = TestStore(initialState: makeState(routeId: nil, routes: [])) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
        }
        store.exhaustivity = .off

        await store.send(.onAppear)
        #expect(store.state.toast != nil)
        await store.send(.toastDismissed)
        #expect(store.state.toast == nil)
        await store.finish()
    }

    @Test("現在地の配信がある町では配信位置に地図の中心を合わせる")
    @MainActor
    func floatFocusUsesBroadcastCoordinate() async {
        let location = FloatLocation(
            id: "float-1", districtId: "district",
            coordinate: Coordinate(latitude: 35.25, longitude: 139.5)
        )
        let store = TestStore(initialState: makeState(locations: [location])) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
        }
        store.exhaustivity = .off

        await store.send(.floatFocusTapped)
        #expect(store.state.mapRegion.center.latitude == 35.25)
        #expect(store.state.mapRegion.center.longitude == 139.5)
        #expect(store.state.toast == nil)
        await store.finish()
    }

    @Test("地図上の点を押すと対応するPointEntryを詳細状態に保持する")
    @MainActor
    func pointTapSelectsPointDetail() async {
        let point = Point(
            id: "point-1", routeId: "route",
            coordinate: Coordinate(latitude: 35, longitude: 139)
        )
        let entry = PointEntry(point, checkpoint: nil, performance: nil)
        let store = TestStore(initialState: makeState(routeId: "route")) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
        }
        await store.send(.pointTapped(entry)) {
            $0.detail = .point(entry)
        }
        #expect(store.state.detail?.id == "point-1")
        await store.finish()
    }

    @Test("経路を取得できたら読み込み表示を終了し選択した経路を維持する")
    @MainActor
    func matchingRouteResultClearsLoading() async {
        let route = AppStateFixture.route(id: "route")
        var state = makeState(routeId: route.id)
        state.replay = .stop
        state.isRouteLoading = true
        let store = TestStore(initialState: state) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
        }
        store.exhaustivity = .off
        await store.send(
            .routeLoaded(
                routeId: route.id,
                requestGeneration: 0,
                result: .success(RoutePack(route: route, points: [], passages: []))
            )
        ) {
            $0.isRouteLoading = false
            $0.replay = .initial(route.id)
        }
        #expect(!store.state.isRouteLoading)
        #expect(store.state.selectedRouteId == route.id)
        #expect(store.state.replay == .initial(route.id))
        #expect(!store.state.isReplayEnable)
        await store.finish()
    }

    @Test("位置マーカータップは現在選択中の点や経路を解除しない")
    @MainActor
    func locationTapIsNoop() async {
        let location = FloatLocation(
            id: "float-1", districtId: "district",
            coordinate: Coordinate(latitude: 35, longitude: 139)
        )
        let state = makeState(routeId: "route", locations: [location])
        guard let entry = state.float else {
            Issue.record("expected the district float entry")
            return
        }
        let store = TestStore(initialState: state) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
        }

        await store.send(.locationTapped(entry))
        #expect(store.state.selectedRouteId == "route")
        await store.finish()
    }

    @Test("複数の公開経路の候補から選択中IDだけを除外して再生可否を計算する")
    func alternateRoutesExcludeCurrentSelection() {
        let selected = AppStateFixture.route(id: "selected")
        let backup = AppStateFixture.route(id: "backup")
        let newer = AppStateFixture.route(id: "newer")
        let state = makeState(
            routeId: selected.id,
            routes: [backup, selected, newer],
            points: [point(id: "selected-point", routeId: selected.id)],
            appStateRouteId: selected.id
        )

        #expect(state.selected?.id == selected.id)
        #expect(Set(state.others.map(\.id)) == Set([backup.id, newer.id]))
        #expect(state.isReplayEnable)
        #expect(state.hasDisplayableContent)
        #expect(state.periods.map(\.id) == ["period"])
    }

    @Test("公開経路が複数存在しても未選択なら候補として別経路を表示せず再生を無効にする")
    func unselectedRouteDoesNotOfferAlternatesOrReplay() {
        let first = AppStateFixture.route(id: "first")
        let second = AppStateFixture.route(id: "second")
        let state = makeState(routeId: nil, routes: [first, second])

        #expect(state.selected == nil)
        #expect(state.routes.count == 2)
        #expect(state.others.isEmpty)
        #expect(!state.isReplayEnable)
        #expect(state.hasDisplayableContent)
    }

    @Test("経路が存在しなくても位置配信中なら地図の表示内容を持つ")
    func locationOnlyDistrictIsDisplayable() {
        let location = FloatLocation(
            id: "live", districtId: "district",
            coordinate: Coordinate(latitude: 35.4, longitude: 139.6)
        )
        let state = makeState(routeId: nil, routes: [], locations: [location])
        #expect(state.hasDisplayableContent)
        #expect(state.float?.floatLocation.id == location.id)
        #expect(state.others.isEmpty)
        #expect(!state.isReplayEnable)
    }

    private func makeState(
        routeId: Route.ID? = nil,
        routes: [Route] = [AppStateFixture.route()],
        locations: [FloatLocation] = [],
        points: [Point] = [],
        appStateRouteId: Route.ID? = nil
    ) -> PublicRouteFeature.State {
        let district = AppStateFixture.district()
        let mapRegion = Shared(
            value: MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 35, longitude: 139),
                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
            ))
        return PublicRouteFeature.State(
            districtId: district.id,
            district: district,
            routeId: routeId,
            appState: Shared<AppState?>(
                value: AppStateFixture.state(
                    routes: routes,
                    locations: locations,
                    points: points,
                    currentRouteId: appStateRouteId
                )
            ),
            mapRegion: mapRegion,
            toast: Shared<MapToast?>(value: nil)
        )
    }

    private func point(id: String, routeId: Route.ID) -> Point {
        Point(
            id: id,
            routeId: routeId,
            coordinate: Coordinate(latitude: 35, longitude: 139)
        )
    }
    @Test("現在地取得に成功したら地図の中心を取得座標へ移動する")
    @MainActor
    func userFocusMovesMapToCurrentLocation() async {
        let provider = RouteMapLocationSpy(
            result: .success(
                CLLocation(latitude: 34.8, longitude: 138.2)
            ))
        let store = TestStore(initialState: makeState()) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
            $0.mapLocationProvider = provider
        }
        store.exhaustivity = .off

        await store.send(.userFocusTapped)
        await store.receive(.userLocationReceived(Coordinate(latitude: 34.8, longitude: 138.2)))
        #expect(store.state.mapRegion.center.latitude == 34.8)
        #expect(store.state.mapRegion.center.longitude == 138.2)
        await store.finish()
        #expect(await provider.locationRequests == 1)
    }

    @Test("現在地が読み込み中なら位置取得失敗を表示して自動消去できる")
    @MainActor
    func unavailableUserLocationShowsToast() async {
        let provider = RouteMapLocationSpy(result: .loading)
        let store = TestStore(initialState: makeState()) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
            $0.mapLocationProvider = provider
        }
        store.exhaustivity = .off

        await store.send(.userFocusTapped)
        await store.receive(.userLocationFailed("現在地を取得できませんでした。"))
        #expect(store.state.toast != nil)
        await store.send(.toastDismissed)
        #expect(store.state.toast == nil)
        await store.finish()
        #expect(await provider.locationRequests == 1)
    }

    @Test("現在地取得失敗の通知は3秒後に消去され、同じエラーを繰り返し表示しない")
    @MainActor
    func userLocationErrorToastExpiresAfterThreeSeconds() async {
        let clock = TestClock()
        let store = TestStore(initialState: makeState()) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
            $0.continuousClock = clock
        }
        store.exhaustivity = .off

        await store.send(.userLocationFailed("GPS timeout"))
        #expect(store.state.toast != nil)
        await clock.advance(by: .seconds(3))
        await store.receive(.toastDismissed)
        #expect(store.state.toast == nil)
        await store.finish()
    }

    @Test("位置配信中の町がなければ地図中心を変えず通知を示す")
    @MainActor
    func absentFloatLocationShowsUnavailableNotice() async {
        let store = TestStore(initialState: makeState()) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
        }
        store.exhaustivity = .off
        let before = store.state.mapRegion

        await store.send(.floatFocusTapped)
        #expect(store.state.mapRegion.center.latitude == before.center.latitude)
        #expect(store.state.toast != nil)
        await store.send(.toastDismissed)
        #expect(store.state.toast == nil)
        await store.finish()
    }

    @Test("選択中の経路の読み込み失敗はユーザーへ理由を通知する")
    @MainActor
    func routeFailureProducesErrorToast() async {
        var state = makeState(routeId: "route")
        state.isRouteLoading = true
        let store = TestStore(initialState: state) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
        }
        store.exhaustivity = .off
        let error = AppError.be(.network("offline"))

        await store.send(.routeLoaded(routeId: "route", requestGeneration: 0, result: .failure(error)))
        #expect(!store.state.isRouteLoading)
        #expect(store.state.replay == .stop)
        #expect(!store.state.isReplayEnable)
        #expect(store.state.toast != nil)
        await store.send(.toastDismissed)
        #expect(store.state.toast == nil)
        await store.finish()
    }

    @Test("同じ経路の再取得失敗後は旧Pointが残っていてもReplayを開始できない")
    @MainActor
    func failedSameRouteReloadCannotUseCachedPoints() async throws {
        let route = AppStateFixture.route(id: "route")
        let oldPoint = point(id: "old-point", routeId: route.id)
        let initialState = makeState(
            routeId: route.id,
            routes: [route],
            points: [oldPoint],
            appStateRouteId: route.id
        )
        let entry = try #require(initialState.selected)
        let spy = RouteLoadUseCaseSpy(isDeferred: true)
        let store = TestStore(initialState: initialState) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
            $0[LoadRouteStateUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        #expect(store.state.isReplayEnable)
        await store.send(.selected(entry))
        await spy.waitForRequest(route.id)
        #expect(store.state.points.map(\.id) == [oldPoint.id])
        #expect(!store.state.isReplayEnable)

        let error = AppError.be(.network("offline"))
        await spy.fail(route.id, with: error)
        await store.receive(
            .routeLoaded(
                routeId: route.id,
                requestGeneration: 1,
                result: .failure(error)
            ))

        #expect(store.state.points.map(\.id) == [oldPoint.id])
        #expect(store.state.replay == .stop)
        #expect(!store.state.isReplayEnable)
        await store.send(.replayTapped)
        #expect(store.state.replay == .stop)
        await store.finish()
    }

    @Test("同じ経路の再取得がsuccess(nil)なら旧PointでReplayを開始できない")
    @MainActor
    func emptySameRouteReloadCannotUseCachedPoints() async throws {
        let route = AppStateFixture.route(id: "route")
        let oldPoint = point(id: "old-point", routeId: route.id)
        let initialState = makeState(
            routeId: route.id,
            routes: [route],
            points: [oldPoint],
            appStateRouteId: route.id
        )
        let entry = try #require(initialState.selected)
        let spy = RouteLoadUseCaseSpy(isDeferred: true)
        let store = TestStore(initialState: initialState) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
            $0[LoadRouteStateUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        #expect(store.state.isReplayEnable)
        await store.send(.selected(entry))
        await spy.waitForRequest(route.id)
        await spy.complete(route.id, with: nil)
        await store.receive(
            .routeLoaded(
                routeId: route.id,
                requestGeneration: 1,
                result: .success(nil)
            ))

        #expect(store.state.points.map(\.id) == [oldPoint.id])
        #expect(store.state.replay == .stop)
        #expect(!store.state.isReplayEnable)
        await store.send(.replayTapped)
        #expect(store.state.replay == .stop)
        await store.finish()
    }

    @Test("取得失敗後の再取得成功でPointが揃うと再生できる")
    @MainActor
    func routeRetryEnablesReplayAfterSuccessfulLoad() async throws {
        let route = AppStateFixture.route()
        let routePoint = point(id: "point", routeId: route.id)
        let pack = RoutePack(route: route, points: [routePoint], passages: [])
        var state = makeState(
            routeId: route.id,
            routes: [route]
        )
        state.isRouteLoading = true
        let entry = try #require(state.selected)
        let store = TestStore(initialState: state) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
            $0[LoadRouteStateUseCaseKey.self] = RouteLoadUseCaseSpy(
                responses: [route.id: pack]
            )
        }
        store.exhaustivity = .off

        await store.send(
            .routeLoaded(
                routeId: route.id,
                requestGeneration: 0,
                result: .failure(.be(.network("offline")))
            ))
        #expect(!store.state.isRouteLoading)
        #expect(!store.state.isReplayEnable)
        await store.send(.toastDismissed)

        await store.send(.selected(entry))
        #expect(store.state.isRouteLoading)
        #expect(store.state.replay == .stop)
        #expect(!store.state.isReplayEnable)
        await store.receive(.routeLoaded(routeId: route.id, requestGeneration: 1, result: .success(pack)))
        #expect(store.state.replay == .initial(route.id))
        #expect(store.state.isReplayEnable)
        await store.send(.replayTapped)
        #expect(store.state.replay == .start)
        await store.finish()
    }

    @Test("別の経路を選択したら選択IDを更新し、対応するUseCaseを起動する")
    @MainActor
    func selectingRouteLoadsSelectedRoute() async throws {
        let spy = RouteLoadUseCaseSpy()
        let state = makeState(routeId: nil)
        let entry = try #require(state.routes.first)
        let store = TestStore(initialState: state) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
            $0[LoadRouteStateUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        await store.send(.selected(entry))
        await store.receive(.routeLoaded(routeId: entry.id, requestGeneration: 1, result: .success(nil)))
        #expect(store.state.selectedRouteId == entry.id)
        #expect(store.state.replay == .stop)
        #expect(!store.state.isRouteLoading)
        #expect(await spy.routeIDs == [entry.id])
        await store.finish()
    }

    @Test("経路表示中に再訪したときは同じ経路を再読込する")
    @MainActor
    func onAppearReloadsActiveRoute() async {
        let spy = RouteLoadUseCaseSpy()
        let store = TestStore(initialState: makeState(routeId: "route")) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
            $0[LoadRouteStateUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        await store.send(.onAppear)
        await store.receive(.routeLoaded(routeId: "route", requestGeneration: 1, result: .success(nil)))
        #expect(!store.state.isRouteLoading)
        #expect(await spy.routeIDs == ["route"])
        await store.finish()
    }

    @Test("日程選択時に旧Replayを止め取得成功後に選択Routeで初期化する")
    @MainActor
    func selectingRouteStopsOldReplayUntilLoaded() async throws {
        let routeA = AppStateFixture.route(id: "route-a")
        let routeB = AppStateFixture.route(id: "route-b")
        let pointA = point(id: "point-a", routeId: routeA.id)
        let pointB = point(id: "point-b", routeId: routeB.id)
        let packB = RoutePack(route: routeB, points: [pointB], passages: [])
        var state = makeState(
            routeId: routeA.id,
            routes: [routeA, routeB],
            points: [pointA],
            appStateRouteId: routeA.id
        )
        state.replay = .start
        let entryB = try #require(state.routes.first { $0.id == routeB.id })
        let spy = RouteLoadUseCaseSpy(isDeferred: true)
        let store = TestStore(initialState: state) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
            $0[LoadRouteStateUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        await store.send(.selected(entryB))
        await spy.waitForRequest(routeB.id)
        #expect(store.state.selectedRouteId == routeB.id)
        #expect(store.state.replay == .stop)
        #expect(store.state.isRouteLoading)
        #expect(!store.state.isReplayEnable)

        await spy.complete(routeB.id, with: packB)
        await store.receive(.routeLoaded(routeId: routeB.id, requestGeneration: 1, result: .success(packB)))
        #expect(!store.state.isRouteLoading)
        #expect(store.state.replay == .initial(routeB.id))
        #expect(store.state.points.map(\.id) == [pointB.id])
        #expect(store.state.isReplayEnable)
        await store.send(.replayTapped)
        #expect(store.state.replay == .start)
        await store.finish()
    }

    @Test("A・Bの遅着応答でCのロード状態と再生対象を変えない")
    @MainActor
    func lateRouteResponsesDoNotReplaceLatestSelection() async throws {
        let routeA = AppStateFixture.route(id: "route-a")
        let routeB = AppStateFixture.route(id: "route-b")
        let routeC = AppStateFixture.route(id: "route-c")
        let pointA = point(id: "point-a", routeId: routeA.id)
        let pointC = point(id: "point-c", routeId: routeC.id)
        let packA = RoutePack(route: routeA, points: [pointA], passages: [])
        let packC = RoutePack(route: routeC, points: [pointC], passages: [])
        let initialState = makeState(
            routes: [routeA, routeB, routeC],
            points: [pointC],
            appStateRouteId: routeC.id
        )
        let entryA = try #require(initialState.routes.first { $0.id == routeA.id })
        let entryB = try #require(initialState.routes.first { $0.id == routeB.id })
        let entryC = try #require(initialState.routes.first { $0.id == routeC.id })
        let spy = RouteLoadUseCaseSpy(isDeferred: true)
        let store = TestStore(initialState: initialState) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
            $0[LoadRouteStateUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        await store.send(.selected(entryA))
        await spy.waitForRequest(routeA.id)
        #expect(store.state.replay == .stop)
        await store.send(.selected(entryB))
        await spy.waitForRequest(routeB.id)
        await store.send(.selected(entryC))
        await spy.waitForRequest(routeC.id)
        #expect(store.state.selectedRouteId == routeC.id)
        #expect(store.state.isRouteLoading)
        #expect(store.state.replay == .stop)
        #expect(!store.state.isReplayEnable)
        await store.send(.replayTapped)
        #expect(store.state.replay == .stop)

        let error = AppError.be(.network("offline"))
        await spy.complete(routeA.id, with: packA)
        await spy.fail(routeB.id, with: error)
        #expect(store.state.selectedRouteId == routeC.id)
        #expect(store.state.isRouteLoading)
        #expect(store.state.replay == .stop)
        #expect(store.state.toast == nil)

        await spy.complete(routeC.id, with: packC)
        await store.receive(.routeLoaded(routeId: routeC.id, requestGeneration: 3, result: .success(packC)))
        #expect(store.state.replay == .initial(routeC.id))
        #expect(store.state.isReplayEnable)
        await store.send(.replayTapped)
        #expect(store.state.replay == .start)
        await store.finish()
    }

    @Test("A・B・Aの古い取得応答で最新Aのロード状態とReplayを変えない")
    @MainActor
    func lateRepeatedRouteResponseDoesNotReplaceLatestRequest() async throws {
        let routeA = AppStateFixture.route(id: "route-a")
        let routeB = AppStateFixture.route(id: "route-b")
        let pointA = point(id: "point-a", routeId: routeA.id)
        let packA = RoutePack(route: routeA, points: [pointA], passages: [])
        let initialState = makeState(routeId: nil, routes: [routeA, routeB])
        let entryA = try #require(initialState.routes.first { $0.id == routeA.id })
        let entryB = try #require(initialState.routes.first { $0.id == routeB.id })
        let spy = RouteLoadUseCaseSpy(isDeferred: true)
        let store = TestStore(initialState: initialState) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
            $0[LoadRouteStateUseCaseKey.self] = spy
        }
        store.exhaustivity = .off

        await store.send(.selected(entryA))
        await spy.waitForRequest(routeA.id, occurrence: 1)
        let firstAGeneration = store.state.routeLoadGeneration
        await store.send(.selected(entryB))
        await spy.waitForRequest(routeB.id)
        let bGeneration = store.state.routeLoadGeneration
        await store.send(.selected(entryA))
        await spy.waitForRequest(routeA.id, occurrence: 2)
        let latestAGeneration = store.state.routeLoadGeneration
        #expect(firstAGeneration != bGeneration)
        #expect(bGeneration != latestAGeneration)
        #expect(store.state.selectedRouteId == routeA.id)
        #expect(store.state.isRouteLoading)
        #expect(store.state.replay == .stop)

        await store.send(
            .routeLoaded(
                routeId: routeA.id,
                requestGeneration: firstAGeneration,
                result: .success(nil)
            ))
        #expect(store.state.isRouteLoading)
        #expect(store.state.replay == .stop)

        await spy.complete(routeA.id, occurrence: 2, with: packA)
        await store.receive(
            .routeLoaded(
                routeId: routeA.id,
                requestGeneration: latestAGeneration,
                result: .success(packA)
            ))
        #expect(!store.state.isRouteLoading)
        #expect(store.state.replay == .initial(routeA.id))
        #expect(store.state.isReplayEnable)
        await store.send(.replayTapped)
        #expect(store.state.replay == .start)

        await store.send(
            .routeLoaded(
                routeId: routeA.id,
                requestGeneration: firstAGeneration,
                result: .success(nil)
            ))
        await store.send(
            .routeLoaded(
                routeId: routeB.id,
                requestGeneration: bGeneration,
                result: .failure(.be(.network("offline")))
            ))
        #expect(!store.state.isRouteLoading)
        #expect(store.state.replay == .start)

        await spy.complete(routeA.id, occurrence: 1, with: packA)
        await spy.fail(routeB.id, with: .be(.network("offline")))
        await store.finish()
        #expect(!store.state.isRouteLoading)
        #expect(store.state.replay == .start)
        #expect(store.state.toast == nil)
    }

    @Test("現在地取得APIが失敗した時は元のエラーを示し表示座標を維持する")
    @MainActor
    func failedUserLocationRequestPreservesRegion() async {
        let error = AppError.be(.network("gps offline"))
        let provider = RouteMapLocationSpy(result: .failure(error))
        let store = TestStore(initialState: makeState()) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
            $0.mapLocationProvider = provider
        }
        store.exhaustivity = .off
        let original = store.state.mapRegion

        await store.send(.userFocusTapped)
        await store.receive(.userLocationFailed(error.message))
        #expect(store.state.toast != nil)
        #expect(store.state.mapRegion.center.latitude == original.center.latitude)
        #expect(store.state.mapRegion.center.longitude == original.center.longitude)
        #expect(await provider.locationRequests == 1)
        await store.send(.toastDismissed)
        await store.finish()
    }

    @Test("開催時間中に経路だけが配信され位置が未配信なら停止通知を表示する")
    @MainActor
    func activePeriodWithoutFloatShowsLocationNotice() async {
        let currentPeriod = AppStateFixture.period()
        let activeAt = currentPeriod.date.toDate.addingTimeInterval(10 * 60 * 60)
        let store = TestStore(initialState: makeState(routeId: nil)) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
            $0.date.now = activeAt
        }
        store.exhaustivity = .off

        await store.send(.onAppear)
        #expect(store.state.toast != nil)
        #expect(store.state.routes.count == 1)
        await store.send(.toastDismissed)
        #expect(store.state.toast == nil)
        await store.finish()
    }

    @Test("開催時間外に経路がある町を開く場合は位置配信停止通知を出さない")
    @MainActor
    func routeOutsideFestivalHoursOpensWithoutToast() async {
        let store = TestStore(initialState: makeState(routeId: nil)) {
            PublicRouteFeature()
        } withDependencies: {
            $0.installPublicRouteTestDependencies()
        }
        store.exhaustivity = .off

        await store.send(.onAppear)
        #expect(store.state.toast == nil)
        #expect(!store.state.isRouteLoading)
        #expect(store.state.routes.count == 1)
        await store.finish()
    }

}

private actor RouteMapLocationSpy: MapLocationProviderProtocol {
    let result: AsyncValue<CLLocation>
    private(set) var locationRequests = 0

    init(result: AsyncValue<CLLocation>) { self.result = result }

    func requestPermission() async {}
    func startTracking() async {}
    func stopTracking() async {}
    func getLocation() async -> AsyncValue<CLLocation> {
        locationRequests += 1
        return result
    }
    var isTracking: Bool { get async { false } }
}

private extension DependencyValues {
    mutating func installPublicRouteTestDependencies() {
        installTestSpies()
        continuousClock = TestClock()
        date.now = Date(timeIntervalSince1970: 0)
    }
}
