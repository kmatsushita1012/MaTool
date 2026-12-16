import Foundation
import Dependencies
import Shared

// MARK: - Dependencies
enum SceneUsecaseKey: DependencyKey {
    static let liveValue: SceneUsecaseProtocol = SceneUsecase()
}

// MARK: - SceneUsecaseProtocol
protocol SceneUsecaseProtocol: Sendable {
    func fetchLaunchFestivalPack(festivalId: Festival.ID, user: UserRole, now: Date) async throws -> LaunchFestivalPack
    func fetchLaunchFestivalPack(districtId: District.ID, user: UserRole, now: Date) async throws -> LaunchFestivalPack
    func fetchLaunchDistrictPack(districtId: District.ID, user: UserRole, now: Date, periodId: Period.ID?) async throws
        -> LaunchDistrictPack
}

extension SceneUsecaseProtocol {
    func fetchLaunchFestivalPack(festivalId: Festival.ID, user: UserRole) async throws -> LaunchFestivalPack {
        try await fetchLaunchFestivalPack(festivalId: festivalId, user: user, now: .now)
    }

    func fetchLaunchFestivalPack(districtId: District.ID, user: UserRole) async throws -> LaunchFestivalPack {
        try await fetchLaunchFestivalPack(districtId: districtId, user: user, now: .now)
    }

    func fetchLaunchDistrictPack(districtId: District.ID, user: UserRole, now: Date) async throws -> LaunchDistrictPack
    {
        try await fetchLaunchDistrictPack(districtId: districtId, user: user, now: now, periodId: nil)
    }

    func fetchLaunchDistrictPack(districtId: District.ID, user: UserRole) async throws -> LaunchDistrictPack {
        try await fetchLaunchDistrictPack(districtId: districtId, user: user, now: .now, periodId: nil)
    }

    func fetchLaunchDistrictPack(districtId: District.ID, user: UserRole, periodId: Period.ID?) async throws
        -> LaunchDistrictPack
    {
        try await fetchLaunchDistrictPack(districtId: districtId, user: user, now: .now, periodId: periodId)
    }
}

// MARK: - SceneUsecase
struct SceneUsecase: SceneUsecaseProtocol {
    @Dependency(FestivalRepositoryKey.self) var festivalRepository
    @Dependency(DistrictRepositoryKey.self) var districtRepository
    @Dependency(ActiveEditionRepositoryKey.self) var activeEditionRepository
    @Dependency(EditionRepositoryKey.self) var editionRepository
    @Dependency(PeriodRepositoryKey.self) var periodRepository
    @Dependency(LocationRepositoryKey.self) var floatLocationRepository
    @Dependency(CheckpointRepositoryKey.self) var checkpointRepository
    @Dependency(HazardSectionRepositoryKey.self) var hazardRepository
    @Dependency(PerformanceRepositoryKey.self) var performanceRepository
    @Dependency(RouteRepositoryKey.self) var routeRepository
    @Dependency(PointRepositoryKey.self) var pointRepository
    @Dependency(PassageRepositoryKey.self) var passageRepository

    // MARK: - LaunchFestival
    func fetchLaunchFestivalPack(festivalId: Festival.ID, user: UserRole, now: Date) async throws -> LaunchFestivalPack
    {
        switch user {
        case .guest, .advertiser:
            return try await fetchUserLaunchPack(festivalId: festivalId, now: now, isLoginAllowed: true)
        case let .headquarter(userFestivalId):
            guard userFestivalId == festivalId else {
                return try await fetchUserLaunchPack(festivalId: festivalId, now: now, isLoginAllowed: true)
            }
            return try await fetchAdminLaunchPack(festivalId: festivalId, user: user, now: now, isLoginAllowed: true)
        case let .district(userDistrictId):
            // 認証元Districtの状態確認に対象祭の一覧を使い、不要なgetを避ける。
            let districts = try await districtRepository.query(by: festivalId)
            let userDistrict = districts.first { $0.id == userDistrictId && $0.festivalId == festivalId }
            let isLoginAllowed: Bool
            if let userDistrict {
                isLoginAllowed = userDistrict.isActive
            } else if let userDistrict = try await districtRepository.get(id: userDistrictId) {
                isLoginAllowed = userDistrict.isActive
            } else {
                isLoginAllowed = false
            }

            guard let userDistrict, userDistrict.isActive else {
                return try await fetchUserLaunchPack(
                    festivalId: festivalId,
                    now: now,
                    prefetchedDistricts: districts,
                    isLoginAllowed: isLoginAllowed
                )
            }
            return try await fetchAdminLaunchPack(
                festivalId: festivalId,
                user: user,
                now: now,
                prefetchedDistricts: districts,
                isLoginAllowed: isLoginAllowed
            )
        }
    }

    func fetchLaunchFestivalPack(districtId: District.ID, user: UserRole, now: Date) async throws -> LaunchFestivalPack
    {
        guard let district = try await districtRepository.get(id: districtId) else {
            throw Error.notFound("District \(districtId) が見つかりません")
        }
        return try await fetchLaunchFestivalPack(festivalId: district.festivalId, user: user, now: now)
    }

    // MARK: Admin
    private func fetchAdminLaunchPack(
        festivalId: Festival.ID,
        user: UserRole,
        now: Date,
        prefetchedDistricts: [District]? = nil,
        isLoginAllowed: Bool
    ) async throws -> LaunchFestivalPack {
        async let festivalTask = festivalRepository.get(id: festivalId)
        async let checkpointsTask = checkpointRepository.query(by: festivalId)
        async let hazardSectionsTask = hazardRepository.query(by: festivalId)
        async let editionTask = resolveActiveEdition(
            festivalId: festivalId,
            activeEditionRepository: activeEditionRepository,
            editionRepository: editionRepository
        )

        let districts: [District]
        if let prefetchedDistricts {
            districts = prefetchedDistricts
        } else {
            districts = try await districtRepository.query(by: festivalId)
        }

        guard let festival = try await festivalTask else {
            throw Error.notFound("Festival \(festivalId) が見つかりません")
        }
        let edition = try await editionTask
        let periods: [Period]
        if let edition {
            periods = try await periodRepository.query(byEditionId: edition.id)
        } else {
            periods = []
        }
        let locations: [FloatLocation]
        if LocationPublicAccess.isPublic(now: now, periods: periods) {
            locations = try await floatLocationRepository.query(by: festival.id)
        } else if case let .district(districtId) = user {
            let location = try await floatLocationRepository.get(festivalId: festival.id, districtId: districtId)
            locations = location.map { [$0] } ?? []
        } else {
            locations = []
        }

        return LaunchFestivalPack(
            festival: festival,
            edition: edition,
            districts: districts.filter(\.isActive),
            periods: periods,
            locations: locations,
            checkpoints: try await checkpointsTask,
            hazardSections: try await hazardSectionsTask,
            isLoginAllowed: isLoginAllowed
        )
    }

    // MARK: Public
    private func fetchUserLaunchPack(
        festivalId: Festival.ID,
        now: Date,
        prefetchedDistricts: [District]? = nil,
        isLoginAllowed: Bool
    ) async throws -> LaunchFestivalPack {
        async let festivalTask = festivalRepository.get(id: festivalId)
        async let editionTask = resolveActiveEdition(
            festivalId: festivalId,
            activeEditionRepository: activeEditionRepository,
            editionRepository: editionRepository
        )

        let districts: [District]
        if let prefetchedDistricts {
            districts = prefetchedDistricts
        } else {
            districts = try await districtRepository.query(by: festivalId)
        }

        guard let festival = try await festivalTask else {
            throw Error.notFound("Festival \(festivalId) が見つかりません")
        }
        let edition = try await editionTask
        let periods: [Period]
        if let edition {
            periods = try await periodRepository.query(byEditionId: edition.id)
        } else {
            periods = []
        }
        let locations: [FloatLocation]
        if LocationPublicAccess.isPublic(now: now, periods: periods) {
            locations = try await floatLocationRepository.query(by: festival.id)
        } else {
            locations = []
        }

        return LaunchFestivalPack(
            festival: festival,
            edition: edition,
            districts: districts.filter(\.isActive),
            periods: periods,
            locations: locations,
            checkpoints: [],
            hazardSections: [],
            isLoginAllowed: isLoginAllowed
        )
    }

    // MARK: - LaunchDistrict
    func fetchLaunchDistrictPack(districtId: District.ID, user: UserRole, now: Date, periodId: Period.ID?) async throws
        -> LaunchDistrictPack
    {
        async let districtTask = getDistrict(districtId)
        async let performances = performanceRepository.query(by: districtId)
        let district = try await districtTask
        let districtUser = districtRoleOrGuest(user, district: district)

        guard
            let edition = try await resolveActiveEdition(
                festivalId: district.festivalId,
                activeEditionRepository: activeEditionRepository,
                editionRepository: editionRepository
            )
        else {
            return LaunchDistrictPack(
                editionId: nil,
                performances: try await performances,
                routes: [],
                points: [],
                passages: [],
                currentRouteId: nil
            )
        }

        async let periodsTask = periodRepository.query(byEditionId: edition.id)
        async let routesTask = routeRepository.query(by: districtId, editionId: edition.id)
        let (routes, periods) = try await (routesTask, periodsTask)

        let filteredRoutes = routes.filter {
            isVisible(visibility: $0.visibility, user: districtUser, district: district)
        }

        let routeWithPeriod: [(route: Route, period: Period)] = filteredRoutes.compactMap { route in
            if let period = periods.first(where: { $0.id == route.periodId }) {
                return (route, period)
            }
            return nil
        }

        // 優先度順にソート

        let sorted = routeWithPeriod.sorted {
            $0.period.priority(now: now) < $1.period.priority(now: now)
        }

        let currentRoute: Route? = {
            if let periodId,
                let requested = routeWithPeriod.first(where: { $0.route.periodId == periodId })
            {
                return requested.route
            }
            return sorted.first?.route
        }()
        let points: [Point]
        let passages: [RoutePassage]
        if let currentRoute {
            async let pointsTask = pointRepository.query(by: currentRoute.id)
            async let passagesTask = passageRepository.query(by: currentRoute.id)
            (points, passages) = try await (pointsTask, passagesTask)
        } else {
            points = []
            passages = []
        }
        let sanitizedPoints =
            currentRoute.map {
                removeTimeIfNeeded(
                    routeVisibility: $0.visibility, district: district, points: points, user: districtUser)
            } ?? points

        return .init(
            editionId: edition.id,
            performances: try await performances,
            routes: routeWithPeriod.map(\.route),
            points: sanitizedPoints,
            passages: passages,
            currentRouteId: currentRoute?.id
        )
    }
}

// MARK: - Helpers (copied logic from RouteUsecase)
extension SceneUsecase {
    fileprivate func isVisible(visibility: Visibility, user: UserRole, district: District) -> Bool {
        if visibility == .admin {
            switch user {
            case .guest, .advertiser:
                return false
            case .district(let id):
                return id == district.id
            case .headquarter(let id):
                return id == district.festivalId
            }
        } else {
            return true
        }
    }

    fileprivate func getDistrict(_ id: District.ID) async throws -> District {
        guard let district = try await districtRepository.get(id: id) else {
            throw Error.notFound("指定された地区が見つかりません")
        }
        return district
    }

    fileprivate func removeTimeIfNeeded(
        routeVisibility: Visibility, district: District, points: [Point], user: UserRole
    ) -> [Point] {
        guard routeVisibility == .route else {
            return points
        }

        let hasAccess: Bool
        switch user {
        case .guest, .advertiser:
            hasAccess = false
        case .district(let id):
            hasAccess = id == district.id
        case .headquarter(let id):
            hasAccess = id == district.festivalId
        }

        guard !hasAccess else {
            return points
        }

        return points.map {
            var point = $0
            point.time = nil
            return point
        }
    }
}
