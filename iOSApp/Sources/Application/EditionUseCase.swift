import Dependencies
import Shared

enum EditionUseCaseKey: DependencyKey {
    static let liveValue: any EditionUseCaseProtocol = EditionUseCase()
}

extension DependencyValues {
    var editionUseCase: any EditionUseCaseProtocol {
        get { self[EditionUseCaseKey.self] }
        set { self[EditionUseCaseKey.self] = newValue }
    }
}

protocol EditionUseCaseProtocol: Sendable {
    func fetchList(festivalID: Festival.ID) async throws -> EditionListResponse
    func create(festivalID: Festival.ID, year: Int) async throws -> EditionPack
    func fetch(festivalID: Festival.ID, year: Int) async throws -> EditionPack
}

struct EditionUseCase: EditionUseCaseProtocol {
    @Dependency(EditionDataFetcherKey.self) private var editionDataFetcher

    func fetchList(festivalID: Festival.ID) async throws -> EditionListResponse {
        try await editionDataFetcher.fetchList(festivalID: festivalID)
    }

    func create(festivalID: Festival.ID, year: Int) async throws -> EditionPack {
        try await editionDataFetcher.create(festivalID: festivalID, year: year)
    }

    func fetch(festivalID: Festival.ID, year: Int) async throws -> EditionPack {
        try await editionDataFetcher.fetch(festivalID: festivalID, year: year)
    }
}
