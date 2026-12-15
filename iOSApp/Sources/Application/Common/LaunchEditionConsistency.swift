import Shared

enum LaunchPacksResolution: Sendable {
    case available(festival: LaunchFestivalPack, district: LaunchDistrictPack)
    case festivalOnly(LaunchFestivalPack)
    case festivalFailed(AppError)
    case districtFailed(festival: LaunchFestivalPack, error: AppError)
    case editionMismatch(AppError)
}

func fetchEditionConsistentLaunchPacks(
    districtID: District.ID,
    periodID: Period.ID? = nil,
    using dataFetcher: any SceneDataFetcherProtocol
) async throws -> (festival: LaunchFestivalPack, district: LaunchDistrictPack) {
    switch await resolveLaunchPacks(
        districtID: districtID,
        periodID: periodID,
        using: dataFetcher,
        shouldLoadDistrict: { _ in true }
    ) {
    case .available(let festival, let district):
        return (festival, district)
    case .festivalOnly:
        throw AppError.be(.conflict("地区の起動データを取得できませんでした。再度お試しください。"))
    case .festivalFailed(let error), .districtFailed(_, let error), .editionMismatch(let error):
        throw error
    }
}

func resolveLaunchPacks(
    districtID: District.ID,
    periodID: Period.ID? = nil,
    using dataFetcher: any SceneDataFetcherProtocol,
    shouldLoadDistrict: @Sendable (LaunchFestivalPack) -> Bool
) async -> LaunchPacksResolution {
    let firstPair = await fetchLaunchPair(
        districtID: districtID,
        periodID: periodID,
        using: dataFetcher
    )

    let festivalPack: LaunchFestivalPack
    switch firstPair.festival {
    case .success(let response): festivalPack = response
    case .failure(let error): return .festivalFailed(error)
    }
    guard shouldLoadDistrict(festivalPack) else {
        return .festivalOnly(festivalPack)
    }
    let districtPack: LaunchDistrictPack
    switch firstPair.district {
    case .success(let response): districtPack = response
    case .failure(let error): return .districtFailed(festival: festivalPack, error: error)
    }

    let firstResult = (festival: festivalPack, district: districtPack)
    guard !hasMatchingEdition(firstResult) else {
        return .available(festival: festivalPack, district: districtPack)
    }

    let retriedPair = await fetchLaunchPair(
        districtID: districtID,
        periodID: periodID,
        using: dataFetcher
    )
    let retriedFestivalPack: LaunchFestivalPack
    switch retriedPair.festival {
    case .success(let response): retriedFestivalPack = response
    case .failure(let error): return .festivalFailed(error)
    }
    guard shouldLoadDistrict(retriedFestivalPack) else {
        return .festivalOnly(retriedFestivalPack)
    }
    let retriedDistrictPack: LaunchDistrictPack
    switch retriedPair.district {
    case .success(let response): retriedDistrictPack = response
    case .failure(let error): return .districtFailed(festival: retriedFestivalPack, error: error)
    }

    let retriedResult = (festival: retriedFestivalPack, district: retriedDistrictPack)
    guard hasMatchingEdition(retriedResult) else {
        return .editionMismatch(.be(.conflict("祭典と地区の起動データで有効な年度が一致しません。再度お試しください。")))
    }
    return .available(festival: retriedFestivalPack, district: retriedDistrictPack)
}

private struct LaunchPairResults: Sendable {
    let festival: Result<LaunchFestivalPack, AppError>
    let district: Result<LaunchDistrictPack, AppError>
}

private func fetchLaunchPair(
    districtID: District.ID,
    periodID: Period.ID?,
    using dataFetcher: any SceneDataFetcherProtocol
) async -> LaunchPairResults {
    async let festival = captureLaunchResponse {
        try await dataFetcher.launchFestival(districtId: districtID)
    }
    async let district = captureLaunchResponse {
        try await dataFetcher.launchDistrict(districtId: districtID, periodId: periodID)
    }
    let results = await (festival, district)
    return LaunchPairResults(festival: results.0, district: results.1)
}

private func captureLaunchResponse<Value: Sendable>(
    _ operation: @Sendable () async throws -> Value
) async -> Result<Value, AppError> {
    do {
        return .success(try await operation())
    } catch {
        return .failure(error.asAppError)
    }
}

func isBackendUnauthorized(_ error: AppError) -> Bool {
    if case .be(.unauthorized) = error { return true }
    return false
}

private func hasMatchingEdition(
    _ pair: (festival: LaunchFestivalPack, district: LaunchDistrictPack)
) -> Bool {
    pair.festival.edition?.id == pair.district.editionId
}
