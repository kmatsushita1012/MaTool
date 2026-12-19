import Foundation

public func projectCoordinate(
    _ coordinate: Coordinate,
    ontoSegmentFrom start: Coordinate,
    to end: Coordinate
) -> (coordinate: Coordinate, progress: Double)? {
    guard isFinite(coordinate), isFinite(start), isFinite(end) else { return nil }

    let deltaLongitude = end.longitude - start.longitude
    let deltaLatitude = end.latitude - start.latitude
    let lengthSquared = deltaLongitude * deltaLongitude + deltaLatitude * deltaLatitude
    guard lengthSquared.isFinite, lengthSquared > 0 else { return nil }

    let progress =
        ((coordinate.longitude - start.longitude) * deltaLongitude
            + (coordinate.latitude - start.latitude) * deltaLatitude) / lengthSquared
    guard progress.isFinite else { return nil }

    let projection = Coordinate(
        latitude: start.latitude + progress * deltaLatitude,
        longitude: start.longitude + progress * deltaLongitude
    )
    guard isFinite(projection) else { return nil }
    return (projection, progress)
}

public func orderPointsAlongSegment(
    _ points: [Point],
    from start: Coordinate,
    to end: Coordinate,
    tolerance: Double = 1e-8
) -> [Point]? {
    guard tolerance.isFinite, tolerance >= 0 else { return nil }
    guard !points.isEmpty else { return [] }

    var projectedPoints: [(offset: Int, progress: Double, point: Point)] = []
    projectedPoints.reserveCapacity(points.count)

    for (offset, point) in points.enumerated() {
        guard let projection = projectCoordinate(point.coordinate, ontoSegmentFrom: start, to: end),
            (0...1).contains(projection.progress)
        else {
            return nil
        }

        let latitudeDelta = point.coordinate.latitude - projection.coordinate.latitude
        let longitudeDelta = point.coordinate.longitude - projection.coordinate.longitude
        let distanceSquared = latitudeDelta * latitudeDelta + longitudeDelta * longitudeDelta
        guard distanceSquared.isFinite, distanceSquared <= tolerance * tolerance else { return nil }

        projectedPoints.append((offset, projection.progress, point))
    }

    return projectedPoints.sorted {
        if $0.progress == $1.progress {
            return $0.offset < $1.offset
        }
        return $0.progress < $1.progress
    }.map { $0.point }
}

public func validateFixedRoutePoints(
    _ points: [Point],
    tolerance: Double = 1e-8
) -> Bool {
    guard tolerance.isFinite, tolerance >= 0 else { return false }

    let orderedPoints = orderedRoutePoints(points)
    let festivalIndices = orderedPoints.indices.filter { orderedPoints[$0].owner == .festival }
    guard festivalIndices.count > 1 else { return true }

    for (startIndex, endIndex) in zip(festivalIndices, festivalIndices.dropFirst()) {
        let districtPoints = Array(orderedPoints[(startIndex + 1)..<endIndex])
        guard
            let orderedDistrictPoints = orderPointsAlongSegment(
                districtPoints,
                from: orderedPoints[startIndex].coordinate,
                to: orderedPoints[endIndex].coordinate,
                tolerance: tolerance
            )
        else {
            return false
        }

        guard
            zip(districtPoints, orderedDistrictPoints).allSatisfy({ pair in
                pair.0.id == pair.1.id
            })
        else {
            return false
        }
    }

    return true
}

public func validatePointOwnersUnchanged(
    original: [Point],
    updated: [Point]
) -> Bool {
    let originalPointsByID = Dictionary(grouping: original, by: \.id)

    return updated.allSatisfy { point in
        guard let originalPoints = originalPointsByID[point.id] else { return true }
        return originalPoints.allSatisfy { $0.owner == point.owner }
    }
}

public func validateFestivalPointOrderUnchanged(
    original: [Point],
    updated: [Point]
) -> Bool {
    let originalFestivalIDs = orderedRoutePoints(original)
        .filter { $0.owner == .festival }
        .map(\.id)
    let originalFestivalIDSet = Set(originalFestivalIDs)
    let updatedExistingIDs = orderedRoutePoints(updated)
        .map(\.id)
        .filter(originalFestivalIDSet.contains)

    return preservesRelativeOrder(original: originalFestivalIDs, updated: updatedExistingIDs)
}

public func validateFixedRoutePassages(_ passages: [RoutePassage]) -> Bool {
    let orderedPassages = orderedRoutePassages(passages)
    let festivalIndices = orderedPassages.indices.filter { orderedPassages[$0].owner == .festival }
    guard let firstFestivalIndex = festivalIndices.first,
        let lastFestivalIndex = festivalIndices.last,
        firstFestivalIndex < lastFestivalIndex
    else {
        return true
    }

    return orderedPassages[(firstFestivalIndex + 1)..<lastFestivalIndex].allSatisfy { passage in
        passage.owner != .district || passage.districtId == nil
    }
}

public func validateFestivalPassageOrderUnchanged(
    original: [RoutePassage],
    updated: [RoutePassage]
) -> Bool {
    let originalFestivalIDs = orderedRoutePassages(original)
        .filter { $0.owner == .festival }
        .map(\.id)
    let originalFestivalIDSet = Set(originalFestivalIDs)
    let updatedExistingIDs = orderedRoutePassages(updated)
        .map(\.id)
        .filter(originalFestivalIDSet.contains)

    return preservesRelativeOrder(original: originalFestivalIDs, updated: updatedExistingIDs)
}

private func orderedRoutePoints(_ points: [Point]) -> [Point] {
    points.enumerated().sorted {
        if $0.element.index == $1.element.index {
            return $0.offset < $1.offset
        }
        return $0.element.index < $1.element.index
    }.map { $0.element }
}

private func orderedRoutePassages(_ passages: [RoutePassage]) -> [RoutePassage] {
    passages.enumerated().sorted {
        if $0.element.order == $1.element.order {
            return $0.offset < $1.offset
        }
        return $0.element.order < $1.element.order
    }.map { $0.element }
}

private func preservesRelativeOrder<ID: Hashable>(original: [ID], updated: [ID]) -> Bool {
    let updatedIDs = Set(updated)
    return original.filter(updatedIDs.contains) == updated
}

private func isFinite(_ coordinate: Coordinate) -> Bool {
    coordinate.latitude.isFinite && coordinate.longitude.isFinite
}
