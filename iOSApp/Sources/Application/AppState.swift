import Foundation
import Shared

struct FestivalState: Equatable, Sendable {
    var edition: Edition?
    var festival: Festival
    var sponsorshipCredits: [PublicSponsorshipCredit] = []
    var sponsorshipCreditsStatus: SponsorshipCreditsStatus = .idle
    var districts: [District]
    var periods: [Period]
    var checkpoints: [Checkpoint]
    var hazardSections: [HazardSection]
    var floatLocations: [FloatLocation]

    init(_ pack: LaunchFestivalPack) {
        edition = pack.edition
        festival = pack.festival
        districts = pack.districts
        periods = pack.periods
        checkpoints = pack.checkpoints
        hazardSections = pack.hazardSections

        var locationsByDistrict: [District.ID: FloatLocation] = [:]
        for location in pack.locations {
            if let existing = locationsByDistrict[location.districtId],
                existing.timestamp >= location.timestamp
            {
                continue
            }
            locationsByDistrict[location.districtId] = location
        }
        floatLocations = pack.districts.compactMap { locationsByDistrict[$0.id] }
    }
}

enum SponsorshipCreditsStatus: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed(String)
}

struct RouteState: Equatable, Sendable {
    var route: Route
    var points: [Point]
    var passages: [RoutePassage]

    init(route: Route, points: [Point], passages: [RoutePassage]) {
        self.route = route
        self.points = points.filter { $0.routeId == route.id }
        self.passages = passages.filter { $0.routeId == route.id }
    }

    init(_ pack: RoutePack) {
        self.init(route: pack.route, points: pack.points, passages: pack.passages)
    }
}

struct DistrictState: Equatable, Sendable {
    let districtId: District.ID
    let requestId: UUID
    let editionId: Edition.ID?
    var performances: [Performance]
    var routes: [Route]

    init(
        districtId: District.ID,
        requestId: UUID = UUID(),
        pack: LaunchDistrictPack
    ) {
        self.districtId = districtId
        self.requestId = requestId
        editionId = pack.editionId
        performances = pack.performances
        routes = pack.routes
    }
}

struct AppState: Equatable, Sendable {
    let sessionId: UUID
    var festivalState: FestivalState
    var districtState: DistrictState?
    var routeState: RouteState?
    var districtLoadRequestId: UUID
    var routeLoadRequestId: UUID
    var locationSyncRequestId: UUID

    init(
        festivalState: FestivalState,
        districtState: DistrictState? = nil,
        routeState: RouteState? = nil,
        sessionId: UUID = UUID(),
        districtLoadRequestId: UUID = UUID(),
        routeLoadRequestId: UUID = UUID(),
        locationSyncRequestId: UUID = UUID()
    ) {
        self.sessionId = sessionId
        self.festivalState = festivalState
        self.districtState = districtState
        self.routeState = routeState
        self.districtLoadRequestId = districtLoadRequestId
        self.routeLoadRequestId = routeLoadRequestId
        self.locationSyncRequestId = locationSyncRequestId
    }

    init(
        festivalPack: LaunchFestivalPack,
        districtPack: LaunchDistrictPack? = nil,
        districtId: District.ID? = nil,
        sessionId: UUID = UUID()
    ) {
        let festivalState = FestivalState(festivalPack)
        let districtState: DistrictState? = districtPack.flatMap { pack in
            guard let districtId else { return nil }
            return DistrictState(
                districtId: districtId,
                pack: pack
            )
        }
        let routeState: RouteState? = districtPack.flatMap { pack in
            guard let routeId = pack.currentRouteId,
                let route = districtState?.route(id: routeId)
            else { return nil }
            return RouteState(route: route, points: pack.points, passages: pack.passages)
        }

        self.init(
            festivalState: festivalState,
            districtState: districtState,
            routeState: routeState,
            sessionId: sessionId
        )
    }
}
