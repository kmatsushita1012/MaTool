import Observation
import Shared
import SwiftUI

@MainActor
@Observable
final class RouteEditSession: @preconcurrency Equatable {
    enum EditMode: Equatable {
        case create
        case update
        case preview
    }

    enum Operation: Equatable {
        case add
        case move(Int)
        case insert(Int)
    }

    private(set) var manager: EditManager<[Point]>
    private(set) var route: Route
    private(set) var passages: [RoutePassage]
    private(set) var mode: EditMode
    private(set) var operation: Operation
    private(set) var passageInsertIndex: Int?

    var points: [Point] { manager.value }
    var canUndo: Bool { manager.canUndo }
    var canRedo: Bool { manager.canRedo }

    init(
        route: Route,
        points: [Point],
        passages: [RoutePassage],
        mode: EditMode,
        operation: Operation = .add,
        passageInsertIndex: Int? = nil
    ) {
        self.manager = EditManager(points.sorted().normalized().reindexed())
        self.route = route
        self.passages = passages
        self.mode = mode
        self.operation = operation
        self.passageInsertIndex = passageInsertIndex
    }

    func updateRouteDescription(_ description: String) {
        route.description = description.isEmpty ? nil : description
    }

    func updateRouteVisibility(_ visibility: Shared.Visibility) {
        route.visibility = visibility
    }

    func handleMapLongPress(at coordinate: Coordinate) {
        switch operation {
        case .add:
            var points = self.points
            points.append(Point(id: UUID().uuidString, routeId: route.id, coordinate: coordinate))
            updatePoints(points)
        case .move(let index):
            guard points.indices.contains(index) else { return }
            var points = self.points
            points[index].coordinate = coordinate
            updatePoints(points)
            operation = .add
        case .insert(let index):
            guard points.indices.contains(index) else { return }
            var points = self.points
            points.insert(Point(id: UUID().uuidString, routeId: route.id, coordinate: coordinate), at: index)
            updatePoints(points)
            operation = .add
        }
    }

    func beginAdding() {
        operation = .add
    }

    func beginMoving(point: Point, at index: Int) {
        updatePoint(point, at: index)
        operation = .move(index)
    }

    func beginInserting(point: Point, at index: Int) {
        updatePoint(point, at: index)
        operation = .insert(index)
    }

    func beginInsertion(at index: Int) {
        operation = .insert(index)
    }

    func updatePoint(_ point: Point, at index: Int) {
        guard points.indices.contains(index) else { return }
        var points = self.points
        points[index] = point
        updatePoints(points)
    }

    func removePoint(at index: Int) {
        guard points.indices.contains(index) else { return }
        var points = self.points
        points.remove(at: index)
        updatePoints(points)
    }

    func upsertPoint(_ point: Point) {
        var points = self.points
        points.upsert(point)
        updatePoints(points)
    }

    func undo() {
        manager.undo()
        operation = .add
    }

    func redo() {
        manager.redo()
        operation = .add
    }

    func replacePassages(_ passages: [RoutePassage]) {
        self.passages = passages
    }

    func setPassageInsertIndex(_ index: Int?) {
        passageInsertIndex = index
    }

    func insertPassage(districtId: District.ID?, memo: String?) {
        let passage = RoutePassage(routeId: route.id, districtId: districtId, memo: memo)
        if let index = passageInsertIndex, (0...passages.count).contains(index) {
            passages.insert(passage, at: index)
        } else {
            passages.append(passage)
        }
        passageInsertIndex = nil
    }

    func deletePassage(at index: Int) {
        passages.remove(at: index)
    }

    func movePassages(from source: IndexSet, to destination: Int) {
        passages.move(fromOffsets: source, toOffset: destination)
    }

    func replaceDraft(route: Route, points: [Point], passages: [RoutePassage]) {
        self.route = route
        mode = .create
        updatePoints(points)
        self.passages = passages
    }

    nonisolated static func == (lhs: RouteEditSession, rhs: RouteEditSession) -> Bool {
        MainActor.assumeIsolated {
            lhs.manager == rhs.manager
                && lhs.route == rhs.route
                && lhs.passages == rhs.passages
                && lhs.mode == rhs.mode
                && lhs.operation == rhs.operation
                && lhs.passageInsertIndex == rhs.passageInsertIndex
        }
    }

    private func updatePoints(_ points: [Point]) {
        manager.apply { $0 = points.normalized().reindexed() }
    }
}
