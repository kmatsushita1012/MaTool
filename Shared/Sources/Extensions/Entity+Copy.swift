import Foundation

public extension Route {
    func copyWith(districtId: District.ID, periodId: Period.ID) -> Self {
        .init(
            id: UUID().uuidString, districtId: districtId, periodId: periodId, visibility: self.visibility,
            description: self.description)
    }
}

public extension Point {
    func copyWith(routeId: Route.ID, owner: Owner? = nil) -> Self {
        .init(
            id: UUID().uuidString,
            routeId: routeId,
            coordinate: self.coordinate,
            time: self.time,
            checkpointId: self.checkpointId,
            performanceId: self.performanceId,
            anchor: self.anchor,
            index: self.index,
            isBoundary: self.isBoundary,
            owner: owner ?? self.owner
        )
    }
}

public extension Array where Element == Point {
    func copyWith(routeId: Route.ID, owner: Point.Owner? = nil) -> Self {
        self.map { $0.copyWith(routeId: routeId, owner: owner) }
    }
}

public extension RoutePassage {
    func copyWith(routeId: Route.ID, owner: Owner? = nil) -> Self {
        .init(
            routeId: routeId,
            districtId: self.districtId,
            memo: self.memo,
            order: self.order,
            owner: owner ?? self.owner
        )
    }
}

public extension Array where Element == RoutePassage {
    func copyWith(routeId: Route.ID, owner: RoutePassage.Owner? = nil) -> Self {
        self.map { $0.copyWith(routeId: routeId, owner: owner) }
    }
}
