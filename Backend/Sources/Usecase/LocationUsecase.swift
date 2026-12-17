//
//  LocationUsecase.swift
//  matool-backend
//
//  Created by 松下和也 on 2025/11/30.
//

import Dependencies
import Shared
import Foundation

// MARK: - Dependencies
enum LocationUsecaseKey: DependencyKey {
    static let liveValue: any LocationUsecaseProtocol = LocationUsecase()
}

// MARK: - LocationUsecaseProtocol
protocol LocationUsecaseProtocol: Sendable {
    func query(by festivalId: String, user: UserRole, now: Date) async throws -> LocationVisibilityResult<
        [FloatLocation]
    >
    func get(districtId: String, user: UserRole, now: Date) async throws -> LocationVisibilityResult<FloatLocation?>
    func put(_ location: FloatLocation, user: UserRole) async throws -> FloatLocation
    func delete(districtId: District.ID, user: UserRole) async throws
}

struct LocationVisibilityResult<Value: Sendable>: Sendable {
    let value: Value
    let nextVisibilityTransition: Date?
}

// MARK: - LocationUsecase
struct LocationUsecase: LocationUsecaseProtocol {
    @Dependency(LocationRepositoryKey.self) var locationRepository
    @Dependency(DistrictRepositoryKey.self) var districtRepository
    @Dependency(FestivalRepositoryKey.self) var festivalRepository
    @Dependency(PeriodRepositoryKey.self) var periodRepository
    @Dependency(ActiveEditionRepositoryKey.self) var activeEditionRepository
    @Dependency(EditionRepositoryKey.self) var editionRepository

    func query(by festivalId: String, user: UserRole, now: Date) async throws -> LocationVisibilityResult<
        [FloatLocation]
    > {
        let periods = try await fetchPeriodsForLocationVisibility(festivalId: festivalId)
        let nextVisibilityTransition = LocationPublicAccess.nextVisibilityTransition(after: now, periods: periods)

        if LocationPublicAccess.isPublic(now: now, periods: periods) {
            let locations = try await locationRepository.query(by: festivalId)
            return .init(value: locations, nextVisibilityTransition: nextVisibilityTransition)
        }

        if case let .district(districtId) = user {
            guard let location = try await locationRepository.get(festivalId: festivalId, districtId: districtId) else {
                return .init(value: [], nextVisibilityTransition: nextVisibilityTransition)
            }
            let district = try await districtRepository.get(id: districtId)
            guard case .district = districtRoleOrGuest(user, district: district) else {
                return .init(value: [], nextVisibilityTransition: nextVisibilityTransition)
            }
            return .init(value: [location], nextVisibilityTransition: nextVisibilityTransition)
        }

        return .init(value: [], nextVisibilityTransition: nextVisibilityTransition)
    }

    func get(districtId: String, user: UserRole, now: Date) async throws -> LocationVisibilityResult<FloatLocation?> {
        guard let district = try await districtRepository.get(id: districtId) else {
            throw Error.notFound("指定された地区が見つかりません")
        }

        let periods = try await fetchPeriodsForLocationVisibility(festivalId: district.festivalId)
        let nextVisibilityTransition = LocationPublicAccess.nextVisibilityTransition(after: now, periods: periods)
        let isPublic = LocationPublicAccess.isPublic(now: now, periods: periods)
        let districtUser = districtRoleOrGuest(user, district: district)
        let canViewOutside = LocationPublicAccess.canViewOutsidePublicHours(user: districtUser, districtId: district.id)

        guard isPublic || canViewOutside else {
            return .init(value: nil, nextVisibilityTransition: nextVisibilityTransition)
        }

        guard let location = try await locationRepository.get(festivalId: district.festivalId, districtId: district.id)
        else {
            throw Error.notFound("位置情報が見つかりません")
        }
        return .init(value: location, nextVisibilityTransition: nextVisibilityTransition)
    }

    func put(_ location: FloatLocation, user: UserRole) async throws -> FloatLocation {
        guard user.id == location.districtId else {
            throw Error.unauthorized("アクセス権限がありません")
        }
        guard let district = try await districtRepository.get(id: location.districtId), district.isActive else {
            throw Error.unauthorized("アクセス権限がありません")
        }
        return try await locationRepository.put(location, festivalId: district.festivalId)
    }

    func delete(districtId: District.ID, user: UserRole) async throws {
        guard user.id == districtId else {
            throw Error.unauthorized("アクセス権限がありません")
        }
        guard let district = try await districtRepository.get(id: districtId), district.isActive else {
            throw Error.unauthorized("アクセス権限がありません")
        }
        try await locationRepository.delete(festivalId: district.festivalId, districtId: district.id)
    }

}

extension LocationUsecase {
    private func fetchPeriodsForLocationVisibility(festivalId: Festival.ID) async throws -> [Period] {
        guard
            let edition = try await resolveActiveEdition(
                festivalId: festivalId,
                activeEditionRepository: activeEditionRepository,
                editionRepository: editionRepository
            )
        else { return [] }
        return try await periodRepository.query(byEditionId: edition.id)
    }

}
