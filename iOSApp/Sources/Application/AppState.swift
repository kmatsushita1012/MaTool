import Foundation
import Shared

struct SponsorshipEntitlementContext: Equatable, Sendable {
    let sessionId: UUID
    let festivalId: Festival.ID
    let editionId: Edition.ID
    let userRole: UserRole
}

struct SponsorshipEntitlement: Equatable, Sendable {
    let context: SponsorshipEntitlementContext
    let plan: SponsorshipPlan?
}

struct FestivalState: Equatable, Sendable {
    var edition: Edition?
    var festival: Festival
    var sponsorshipEntitlement: SponsorshipEntitlement?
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
        sponsorshipEntitlement = nil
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

extension AppState {
    func sponsorshipEntitlementContext(for userRole: UserRole) -> SponsorshipEntitlementContext? {
        guard let edition = festivalState.edition else { return nil }
        return SponsorshipEntitlementContext(
            sessionId: sessionId,
            festivalId: festivalState.festival.id,
            editionId: edition.id,
            userRole: userRole
        )
    }

    func shouldSuppressAdvertisements(for userRole: UserRole) -> Bool {
        guard let context = sponsorshipEntitlementContext(for: userRole),
            let entitlement = festivalState.sponsorshipEntitlement,
            entitlement.context == context
        else { return true }
        return entitlement.plan != nil
    }

    mutating func clearSponsorshipEntitlement() {
        festivalState.sponsorshipEntitlement = Optional<SponsorshipEntitlement>.none
    }

    mutating func clearSponsorshipEntitlement(ifNotMatching context: SponsorshipEntitlementContext) {
        guard sponsorshipEntitlementContext(for: context.userRole) == context else { return }
        guard festivalState.sponsorshipEntitlement?.context != context else { return }
        clearSponsorshipEntitlement()
    }

    mutating func refreshSponsorshipEntitlement(
        context: SponsorshipEntitlementContext,
        response: SponsorshipEntitlementResponse
    ) -> Bool {
        guard sponsorshipEntitlementContext(for: context.userRole) == context else { return false }
        guard response.editionId == context.editionId else {
            clearSponsorshipEntitlement()
            return true
        }
        festivalState.sponsorshipEntitlement = SponsorshipEntitlement(
            context: context,
            plan: response.plan
        )
        return true
    }
}
