import ComposableArchitecture
import Foundation
import Shared

struct DistrictStateLoadContext: Sendable {
    let requestId: UUID
    let sessionId: UUID?
}

enum ConsistentLaunchResponseApplication: Equatable, Sendable {
    case applied
    case districtUnavailable
    case loginNotAllowed
    case stale
}

func beginDistrictStateLoad(in appState: Shared<AppState?>) -> DistrictStateLoadContext {
    let requestId = UUID()
    let sessionId = appState.withLock { current -> UUID? in
        guard var updated = current else { return nil }
        updated.districtLoadRequestId = requestId
        updated.routeLoadRequestId = UUID()
        updated.districtState = nil
        updated.routeState = nil
        current = updated
        return updated.sessionId
    }
    return DistrictStateLoadContext(requestId: requestId, sessionId: sessionId)
}

@discardableResult
func applyDistrictStateResponse(
    _ response: LaunchDistrictPack,
    districtId: District.ID,
    context: DistrictStateLoadContext,
    to appState: Shared<AppState?>
) -> Bool {
    appState.withLock { current in
        guard var updated = current,
            updated.sessionId == context.sessionId,
            updated.districtLoadRequestId == context.requestId,
            updated.district(id: districtId) != nil,
            updated.festivalState.edition?.id == response.editionId
        else { return false }
        updated.districtState = DistrictState(
            districtId: districtId,
            requestId: context.requestId,
            pack: response
        )
        if let routeId = response.currentRouteId,
            let route = updated.districtState?.route(id: routeId)
        {
            updated.routeState = RouteState(route: route, points: response.points, passages: response.passages)
        }
        current = updated
        return true
    }
}

func applyConsistentLaunchResponses(
    festivalPack: LaunchFestivalPack,
    districtPack: LaunchDistrictPack?,
    districtId: District.ID,
    context: DistrictStateLoadContext,
    to appState: Shared<AppState?>
) -> ConsistentLaunchResponseApplication {
    appState.withLock { current in
        guard let existing = current,
            existing.sessionId == context.sessionId,
            existing.districtLoadRequestId == context.requestId
        else { return .stale }

        guard festivalPack.isLoginAllowed else {
            current = festivalOnlyAppState(
                festivalPack: festivalPack,
                sessionId: existing.sessionId,
                districtLoadRequestId: context.requestId
            )
            return .loginNotAllowed
        }
        guard festivalPack.districts.contains(where: { $0.id == districtId }),
            let districtPack
        else {
            current = festivalOnlyAppState(
                festivalPack: festivalPack,
                sessionId: existing.sessionId,
                districtLoadRequestId: context.requestId
            )
            return .districtUnavailable
        }

        var updated = AppState(
            festivalPack: festivalPack,
            districtPack: districtPack,
            districtId: districtId,
            sessionId: existing.sessionId
        )
        updated.districtLoadRequestId = context.requestId
        current = updated
        return .applied
    }
}

private func festivalOnlyAppState(
    festivalPack: LaunchFestivalPack,
    sessionId: UUID,
    districtLoadRequestId: UUID
) -> AppState {
    var appState = AppState(festivalPack: festivalPack, sessionId: sessionId)
    appState.districtLoadRequestId = districtLoadRequestId
    return appState
}

func clearDistrictState(in appState: Shared<AppState?>) {
    appState.withLock { current in
        guard var updated = current else { return }
        updated.districtLoadRequestId = UUID()
        updated.routeLoadRequestId = UUID()
        updated.districtState = nil
        updated.routeState = nil
        current = updated
    }
}
