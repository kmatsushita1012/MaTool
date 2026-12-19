//
//  RouteUsecase.swift
//  matool-backend
//
//  Created by 松下和也 on 2025/11/30.
//

import Foundation
import Dependencies
import Shared

// MARK: - Dependencies
enum RouteUsecaseKey: DependencyKey {
    static let liveValue: RouteUsecaseProtocol = RouteUsecase()
}

// MARK: - RouteUsecaseProtocol
protocol RouteUsecaseProtocol: Sendable {
    func get(id: String, user: UserRole) async throws -> RoutePack
    func history(districtId: District.ID, before editionId: Edition.ID, user: UserRole) async throws
        -> RouteHistoryResponse
    func query(by districtId: String, type: RouteQueryType, now: SimpleDate, user: UserRole) async throws -> [Route]
    func post(districtId: String, pack: RoutePack, user: UserRole) async throws -> RoutePack
    func put(id: String, pack: RoutePack, user: UserRole) async throws -> RoutePack
    func delete(id: String, user: UserRole) async throws
}

extension RouteUsecaseProtocol {
    func query(by districtId: String, type: RouteQueryType, user: UserRole) async throws -> [Route] {
        try await query(by: districtId, type: type, now: .now, user: user)
    }
}

// MARK: - RouteUsecase
struct RouteUsecase: RouteUsecaseProtocol {
    @Dependency(RouteRepositoryKey.self) var routeRepository
    @Dependency(DistrictRepositoryKey.self) var districtRepository
    @Dependency(FestivalRepositoryKey.self) var festivalRepository
    @Dependency(EditionRepositoryKey.self) var editionRepository
    @Dependency(PeriodRepositoryKey.self) var periodRepository
    @Dependency(ActiveEditionRepositoryKey.self) var activeEditionRepository
    @Dependency(PointRepositoryKey.self) var pointRepository
    @Dependency(PassageRepositoryKey.self) var passageRepository

    func get(id: String, user: UserRole) async throws -> RoutePack {
        guard let route = try await routeRepository.get(id: id) else {
            throw Error.notFound("指定されたルートが見つかりません")
        }
        let district = try await getDistrict(route.districtId)
        let districtUser = districtRoleOrGuest(user, district: district)
        let isVisible = isVisible(visibility: route.visibility, user: districtUser, district: district)
        if !isVisible {
            throw Error.forbidden("アクセス権限がありせん。このルートは非公開です。")
        }
        async let pointsTask = pointRepository.query(by: route.id)
        async let passagesTask = passageRepository.query(by: route.id)
        let (points, passages) = try await (pointsTask, passagesTask)
        let sanitizedPoints = removeTimeIfNeeded(
            routeVisibility: route.visibility, district: district, points: points, user: districtUser)

        return .init(route: route, points: sanitizedPoints, passages: passages)
    }

    func history(districtId: District.ID, before editionId: Edition.ID, user: UserRole) async throws
        -> RouteHistoryResponse
    {
        guard case let .district(userDistrictId) = user, userDistrictId == districtId else {
            throw Error.forbidden("対象地区の権限が必要です。")
        }
        guard let district = try await districtRepository.get(id: districtId), district.isActive else {
            throw Error.forbidden("対象地区の権限が必要です。")
        }
        guard let target = try await editionRepository.get(id: editionId),
            target.festivalId == district.festivalId
        else {
            throw Error.notFound("指定されたEditionが見つかりません。")
        }
        let editions = try await editionRepository.query(by: district.festivalId)
            .filter { $0.year < target.year }
            .sorted { $0.year > $1.year }
        var history: [EditionRouteGroup] = []
        for edition in editions {
            async let periodsTask = periodRepository.query(byEditionId: edition.id)
            async let routesTask = routeRepository.query(by: districtId, editionId: edition.id)
            let (periods, routes) = try await (periodsTask, routesTask)
            let periodsById = Dictionary(uniqueKeysWithValues: periods.map { ($0.id, $0) })
            let entries = routes.compactMap { route -> RouteEntry? in
                guard let period = periodsById[route.periodId], period.editionId == edition.id else { return nil }
                return RouteEntry(period: period, route: route)
            }.sorted { lhs, rhs in
                if lhs.period == rhs.period { return lhs.route.id < rhs.route.id }
                return lhs.period < rhs.period
            }
            if !entries.isEmpty {
                history.append(EditionRouteGroup(edition: edition, entries: entries))
            }
        }
        return RouteHistoryResponse(editions: history)
    }

    func query(by districtId: String, type: RouteQueryType, now: SimpleDate, user: UserRole) async throws -> [Route] {
        let district = try await getDistrict(districtId)
        let routes = try await {
            switch type {
            case .all:
                return try await routeRepository.query(by: districtId)
            case .year(let year):
                return try await routeRepository.query(by: districtId, year: year)
            case .latest:
                guard
                    let edition = try await resolveActiveEdition(
                        festivalId: district.festivalId,
                        activeEditionRepository: activeEditionRepository,
                        editionRepository: editionRepository
                    )
                else { return [] }
                return try await routeRepository.query(by: districtId, editionId: edition.id)
            }
        }()
        let districtUser = districtRoleOrGuest(user, district: district)
        let filtered = routes.filter {
            isVisible(visibility: $0.visibility, user: districtUser, district: district)
        }
        return filtered
    }

    func post(districtId: String, pack: RoutePack, user: UserRole) async throws -> RoutePack {
        guard districtId == user.id,
            pack.route.districtId == user.id
        else {
            throw Error.unauthorized("アクセス権限がありません")
        }
        try validateChildRouteIDs(in: pack)
        let district = try await getActiveDistrictForUpdate(districtId)
        try await ensureRouteEditable(district: district)
        let reindexedPoints = pack.points.normalized().reindexed()
        let reindexedPassages = pack.passages.reindexed()
        try validatePoints(reindexedPoints)
        let edition = try await edition(for: pack.route, in: district)
        return try await withEditionWriteLocks(editions: [edition], editionRepository: editionRepository) {
            let lockedEdition = try await self.edition(for: pack.route, in: district)
            guard lockedEdition.id == edition.id else {
                throw Error.conflict("ルートの年度が別の操作で変更されました。")
            }
            async let oldPointsTask = pointRepository.query(by: pack.route.id)
            async let oldPassagesTask = passageRepository.query(by: pack.route.id)
            let (oldPoints, oldPassages) = try await (oldPointsTask, oldPassagesTask)
            let route = try await routeRepository.post(pack.route)
            async let pointsTask = oldPoints.update(
                with: reindexedPoints, separateDeleteAndUpdate: true, repository: pointRepository)
            async let passagesTask = oldPassages.update(
                with: reindexedPassages, separateDeleteAndUpdate: true, repository: passageRepository)
            let (points, passages) = try await (pointsTask, passagesTask)
            return .init(route: route, points: points, passages: passages)
        }
    }

    func put(id: String, pack: RoutePack, user: UserRole) async throws -> RoutePack {
        guard id == pack.route.id else {
            throw Error.badRequest("ルートIDが一致しません")
        }
        guard let old = try await routeRepository.get(id: id) else {
            throw Error.notFound("指定されたルートが見つかりません")
        }
        guard pack.route.districtId == user.id,
            old.districtId == user.id
        else {
            throw Error.unauthorized("アクセス権限がありません")
        }
        try validateChildRouteIDs(in: pack)
        let district = try await getActiveDistrictForUpdate(old.districtId)
        try await ensureRouteEditable(district: district)
        let reindexedPoints = pack.points.normalized().reindexed()
        let reindexedPassages = pack.passages.reindexed()
        try validatePoints(reindexedPoints)
        let sourceEdition = try await edition(for: old, in: district)
        let targetEdition = try await edition(for: pack.route, in: district)
        return try await withEditionWriteLocks(
            editions: [sourceEdition, targetEdition],
            editionRepository: editionRepository
        ) {
            guard let current = try await routeRepository.get(id: id),
                current.districtId == old.districtId,
                current.periodId == old.periodId
            else {
                throw Error.conflict("ルートが別の操作で変更されました。")
            }
            let lockedSourceEdition = try await self.edition(for: current, in: district)
            let lockedTargetEdition = try await self.edition(for: pack.route, in: district)
            guard lockedSourceEdition.id == sourceEdition.id,
                lockedTargetEdition.id == targetEdition.id
            else {
                throw Error.conflict("ルートの年度が別の操作で変更されました。")
            }
            async let oldPointsTask = pointRepository.query(by: pack.route.id)
            async let oldPassagesTask = passageRepository.query(by: pack.route.id)
            let (oldPoints, oldPassages) = try await (oldPointsTask, oldPassagesTask)
            let route = try await routeRepository.put(pack.route)
            async let pointsTask = oldPoints.update(
                with: reindexedPoints, separateDeleteAndUpdate: true, repository: pointRepository)
            async let passagesTask = oldPassages.update(
                with: reindexedPassages, separateDeleteAndUpdate: true, repository: passageRepository)
            let (points, passages) = try await (pointsTask, passagesTask)
            return .init(route: route, points: points, passages: passages)
        }
    }

    func delete(id: String, user: UserRole) async throws {
        guard let old = try await routeRepository.get(id: id) else {
            throw Error.notFound("指定されたルートが見つかりません")
        }
        if old.districtId != user.id {
            throw Error.unauthorized("アクセス権限がありません")
        }
        let district = try await getActiveDistrictForUpdate(old.districtId)
        try await ensureRouteEditable(district: district)
        let edition = try await edition(for: old, in: district)
        try await withEditionWriteLocks(editions: [edition], editionRepository: editionRepository) {
            guard let current = try await routeRepository.get(id: id),
                current.districtId == old.districtId,
                current.periodId == old.periodId
            else {
                throw Error.conflict("ルートが別の操作で変更されました。")
            }
            try await routeRepository.delete(id: id)
            async let pointDeletion = pointRepository.delete(by: id)
            async let passageDeletion = passageRepository.delete(by: id)
            _ = try await (pointDeletion, passageDeletion)
        }
    }
}

extension RouteUsecase {
    private func isVisible(visibility: Visibility, user: UserRole, district: District) -> Bool {
        if visibility == .admin {
            switch user {
            case .guest, .advertiser:
                false
            case .district(let id):
                id == district.id
            case .headquarter(let id):
                id == district.festivalId
            }
        } else {
            true
        }
    }

    private func getDistrict(_ id: District.ID) async throws -> District {
        guard let district = try await districtRepository.get(id: id) else {
            throw Error.notFound("指定された地区が見つかりません")
        }
        return district
    }

    private func getActiveDistrictForUpdate(_ id: District.ID) async throws -> District {
        guard let district = try await districtRepository.get(id: id), district.isActive else {
            throw Error.unauthorized("アクセス権限がありません")
        }
        return district
    }

    private func edition(for route: Route, in district: District) async throws -> Edition {
        guard let period = try await periodRepository.get(id: route.periodId),
            let editionId = period.editionId,
            let edition = try await editionRepository.get(id: editionId),
            edition.festivalId == district.festivalId
        else {
            throw Error.conflict("ルートに紐づくEditionを特定できません。")
        }
        return edition
    }

    private func ensureRouteEditable(district: District) async throws {
        if district.isEditable { return }
        guard let festival = try await festivalRepository.get(id: district.festivalId) else {
            throw Error.notFound("所属する祭典が見つかりません")
        }
        throw Error.forbidden("\(festival.subname)がルートの更新を停止しています。")
    }

    private func validatePoints(_ points: [Point]) throws {
        do {
            try points.validate()
        } catch let error as Point.Error {
            throw Error.badRequest(error.errorDescription ?? "地点データが不正です。")
        }
    }

    private func validateChildRouteIDs(in pack: RoutePack) throws {
        let routeID = pack.route.id
        guard pack.points.allSatisfy({ $0.routeId == routeID }),
            pack.passages.allSatisfy({ $0.routeId == routeID })
        else {
            throw Error.badRequest("ルートと子要素のrouteIdが一致しません。")
        }
    }

    private func removeTimeIfNeeded(routeVisibility: Visibility, district: District, points: [Point], user: UserRole)
        -> [Point]
    {
        guard routeVisibility == .route else {
            return points
        }

        let hasAccess: Bool
        switch user {
        case .guest, .advertiser:
            hasAccess = false
        case .district(let id):
            hasAccess = id == district.id
        case .headquarter(let festivalId):
            hasAccess = festivalId == district.festivalId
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

enum RouteQueryType {
    case all
    case year(Int)
    case latest
}
