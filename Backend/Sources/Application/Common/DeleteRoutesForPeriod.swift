import Shared

func deleteRoutes(
    for period: Period,
    festivalId: Festival.ID,
    districtRepository: any DistrictRepositoryProtocol,
    routeRepository: any RouteRepositoryProtocol,
    pointRepository: any PointRepositoryProtocol,
    passageRepository: any PassageRepositoryProtocol
) async throws {
    guard let editionId = period.editionId else {
        throw Error.conflict("削除対象の日程にEditionが設定されていません。")
    }
    try await deleteRoutes(
        for: [period],
        editionId: editionId,
        festivalId: festivalId,
        districtRepository: districtRepository,
        routeRepository: routeRepository,
        pointRepository: pointRepository,
        passageRepository: passageRepository
    )
}

func deleteRoutes(
    for periods: [Period],
    editionId: Edition.ID,
    festivalId: Festival.ID,
    districtRepository: any DistrictRepositoryProtocol,
    routeRepository: any RouteRepositoryProtocol,
    pointRepository: any PointRepositoryProtocol,
    passageRepository: any PassageRepositoryProtocol
) async throws {
    let periodIds = Set(periods.filter { $0.editionId == editionId }.map(\.id))
    guard periodIds.count == periods.count else {
        throw Error.conflict("削除対象の日程に別のEditionが含まれています。")
    }
    guard !periodIds.isEmpty else { return }

    let districts = try await districtRepository.query(by: festivalId)
    for district in districts {
        let routes = try await routeRepository.query(by: district.id, editionId: editionId)
        for route in routes where periodIds.contains(route.periodId) {
            try await pointRepository.delete(by: route.id)
            try await passageRepository.delete(by: route.id)
            try await routeRepository.delete(route, expectedEditionId: editionId)
        }
    }
}
