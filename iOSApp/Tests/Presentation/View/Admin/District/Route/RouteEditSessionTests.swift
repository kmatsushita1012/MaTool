import Foundation
import Shared
import Testing
@testable import iOSApp

struct RouteEditSessionTests {
    @Test("セッション初期化は編集データを整列し、編集用の状態を読み取り専用で提供する")
    @MainActor
    func initializesDraftAndUpdatesRouteProperties() {
        let route = AppStateFixture.route(description: "old")
        let first = point(id: "first", index: 0)
        let last = point(id: "last", index: 1)
        let session = RouteEditSession(
            route: route,
            points: [last, first],
            passages: [],
            mode: .update
        )

        #expect(session.route == route)
        #expect(session.points == [first, last])
        #expect(session.mode == .update)
        #expect(session.operation == .add)
        #expect(session.passageInsertIndex == nil)
        #expect(!session.canUndo)
        #expect(!session.canRedo)

        session.updateRouteDescription("new")
        #expect(session.route.description == "new")
        session.updateRouteDescription("")
        #expect(session.route.description == nil)
        session.updateRouteVisibility(.route)
        #expect(session.route.visibility == .route)
    }

    @Test("追加・移動・挿入・Undo/RedoはEditManagerの履歴を維持する")
    @MainActor
    func editsPointsAndRestoresHistory() throws {
        let first = point(id: "first", index: 0)
        let last = point(id: "last", index: 1)
        let session = makeSession(points: [first, last])
        let addedCoordinate = Coordinate(latitude: 35.2, longitude: 139.2)

        session.handleMapLongPress(at: addedCoordinate)
        #expect(session.points.count == 3)
        let addedPoint = session.points.first { $0.coordinate == addedCoordinate }
        #expect(addedPoint?.routeId == session.route.id)
        #expect(session.canUndo)

        session.undo()
        #expect(session.points == [first, last])
        #expect(session.canRedo)
        session.redo()
        #expect(session.points.count == 3)
        #expect(!session.canRedo)

        let firstIndex = try #require(session.points.firstIndex { $0.id == first.id })
        session.beginMoving(point: first, at: firstIndex)
        #expect(session.operation == .move(firstIndex))
        let movedCoordinate = Coordinate(latitude: 35.3, longitude: 139.3)
        session.handleMapLongPress(at: movedCoordinate)
        let movedPoint = session.points.first { $0.id == first.id }
        #expect(movedPoint?.coordinate == movedCoordinate)
        #expect(session.operation == .add)

        let lastIndex = try #require(session.points.firstIndex { $0.id == last.id })
        session.beginInserting(point: last, at: lastIndex)
        #expect(session.operation == .insert(lastIndex))
        let insertedCoordinate = Coordinate(latitude: 35.4, longitude: 139.4)
        session.handleMapLongPress(at: insertedCoordinate)
        #expect(session.points.count == 4)
        #expect(session.points.contains { $0.coordinate == insertedCoordinate })
        #expect(session.operation == .add)

        session.beginInsertion(at: 0)
        #expect(session.operation == .insert(0))
        session.undo()
        #expect(session.operation == .add)
    }

    @Test("不正な移動・挿入indexはPointと操作状態を変更しない")
    @MainActor
    func ignoresInvalidMapOperationIndexes() {
        let point = point(id: "point", index: 0)
        let moveSession = makeSession(points: [point], operation: .move(-1))
        moveSession.handleMapLongPress(at: Coordinate(latitude: 36, longitude: 140))
        #expect(moveSession.points == [point])
        #expect(moveSession.operation == .move(-1))
        #expect(!moveSession.canUndo)

        let insertSession = makeSession(points: [], operation: .insert(0))
        insertSession.handleMapLongPress(at: Coordinate(latitude: 36, longitude: 140))
        #expect(insertSession.points.isEmpty)
        #expect(insertSession.operation == .insert(0))
        #expect(!insertSession.canUndo)
    }

    @Test("Point属性更新・削除・upsertは正規化した配列を履歴へ記録する")
    @MainActor
    func updatesRemovesAndUpsertsPoints() {
        let first = point(id: "first", index: 0)
        let last = point(id: "last", index: 1)
        let session = makeSession(points: [first, last])
        var changed = first
        changed.coordinate = Coordinate(latitude: 35.5, longitude: 139.5)

        session.updatePoint(changed, at: 0)
        #expect(session.points[0] == changed)
        session.updatePoint(last, at: 20)
        #expect(session.points.count == 2)

        session.removePoint(at: 1)
        #expect(session.points.map(\.id) == ["first"])
        session.removePoint(at: 20)
        #expect(session.points.map(\.id) == ["first"])

        var replacement = changed
        replacement.coordinate = Coordinate(latitude: 35.6, longitude: 139.6)
        session.upsertPoint(replacement)
        #expect(session.points == [replacement])
        session.undo()
        #expect(session.points.map(\.id) == ["first"])
    }

    @Test("通過町の挿入・移動・削除とRouteコピーは編集セッションへ集約される")
    @MainActor
    func editsPassagesAndReplacesDraftOnCopy() {
        let first = RoutePassage(id: "first", routeId: "route", districtId: "a", memo: "one")
        let last = RoutePassage(id: "last", routeId: "route", districtId: "b", memo: "two")
        let initialPoint = point(id: "initial", index: 0)
        let session = makeSession(points: [initialPoint], passages: [first, last], mode: .preview)
        session.replacePassages([first, last])
        session.setPassageInsertIndex(1)
        session.insertPassage(districtId: "middle", memo: "middle")
        #expect(session.passages.map(\.districtId) == ["a", "middle", "b"])
        #expect(session.passages[1].routeId == session.route.id)
        #expect(session.passageInsertIndex == nil)

        session.setPassageInsertIndex(-1)
        session.insertPassage(districtId: "tail", memo: "tail")
        #expect(session.passages.last?.districtId == "tail")
        session.setPassageInsertIndex(50)
        session.insertPassage(districtId: "last", memo: "last")
        #expect(session.passages.last?.districtId == "last")

        session.movePassages(from: IndexSet(integer: 0), to: session.passages.count)
        #expect(session.passages.first?.districtId == "middle")
        session.deletePassage(at: 0)
        #expect(session.passages.first?.districtId == "b")

        let copiedRoute = AppStateFixture.route(id: "copy", description: "copied")
        let copiedPoint = point(id: "copy-point", index: 0)
        let copiedPassage = RoutePassage(id: "copy-passage", routeId: "copy", districtId: "c")
        session.beginMoving(point: initialPoint, at: 0)
        session.setPassageInsertIndex(0)
        session.replaceDraft(route: copiedRoute, points: [copiedPoint], passages: [copiedPassage])

        #expect(session.route == copiedRoute)
        #expect(session.points == [copiedPoint])
        #expect(session.passages == [copiedPassage])
        #expect(session.mode == .create)
        #expect(session.operation == .move(0))
        #expect(session.passageInsertIndex == 0)
    }

    @Test("編集セッションのEquatableは保持する編集状態を比較する")
    @MainActor
    func equalityTracksSessionState() {
        let first = makeSession(points: [point(id: "first", index: 0)])
        let same = makeSession(points: [point(id: "first", index: 0)])
        #expect(first == same)

        first.updateRouteVisibility(.route)
        #expect(first != same)
    }

    @MainActor
    private func makeSession(
        points: [Point] = [],
        passages: [RoutePassage] = [],
        mode: RouteEditSession.EditMode = .create,
        operation: RouteEditSession.Operation = .add
    ) -> RouteEditSession {
        RouteEditSession(
            route: AppStateFixture.route(),
            points: points,
            passages: passages,
            mode: mode,
            operation: operation
        )
    }

    private func point(id: String, index: Int) -> Point {
        Point(
            id: id,
            routeId: "route",
            coordinate: Coordinate(latitude: 35 + Double(index) / 10, longitude: 139),
            index: index
        )
    }
}
