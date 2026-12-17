import ComposableArchitecture
import Dependencies
import Shared

protocol FetchDistrictUseCaseProtocol: Sendable {
    func callAsFunction(districtId: District.ID) async throws -> DistrictPack
    func fetchAll(festivalId: Festival.ID) async throws -> [District]
}

struct FetchDistrictUseCase: FetchDistrictUseCaseProtocol {
    @Dependency(DistrictDataFetcherKey.self) private var dataFetcher

    func callAsFunction(districtId: District.ID) async throws -> DistrictPack {
        try await dataFetcher.fetch(districtID: districtId)
    }

    func fetchAll(festivalId: Festival.ID) async throws -> [District] {
        try await dataFetcher.fetchAll(festivalID: festivalId)
    }

}

enum FetchDistrictUseCaseKey: DependencyKey {
    static let liveValue: any FetchDistrictUseCaseProtocol = FetchDistrictUseCase()
}
