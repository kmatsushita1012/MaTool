import Foundation
import ComposableArchitecture
import Dependencies
import Shared

protocol FetchLocationUseCaseProtocol: Sendable {
    func callAsFunction(festivalId: Festival.ID, appState: Shared<AppState?>) async throws -> [FloatLocation]
    func refresh(festivalId: Festival.ID, appState: Shared<AppState?>) async throws -> [FloatLocation]
}

struct FetchLocationUseCase: FetchLocationUseCaseProtocol {
    @Dependency(LocationDataFetcherKey.self) private var dataFetcher

    func callAsFunction(festivalId: Festival.ID, appState: Shared<AppState?>) async throws -> [FloatLocation] {
        try await fetch(festivalId: festivalId, appState: appState, refresh: false)
    }

    func refresh(festivalId: Festival.ID, appState: Shared<AppState?>) async throws -> [FloatLocation] {
        try await fetch(festivalId: festivalId, appState: appState, refresh: true)
    }

    private func fetch(
        festivalId: Festival.ID,
        appState: Shared<AppState?>,
        refresh: Bool
    ) async throws -> [FloatLocation] {
        let requestId = UUID()
        let sessionId = appState.withLock { current -> UUID? in
            guard var updated = current,
                updated.festivalState.festival.id == festivalId
            else { return nil }
            updated.locationSyncRequestId = requestId
            current = updated
            return updated.sessionId
        }
        let response: [FloatLocation]
        if refresh {
            response = try await dataFetcher.refreshAll(festivalId: festivalId)
        } else {
            response = try await dataFetcher.fetchAll(festivalId: festivalId)
        }
        guard let sessionId else { return response }
        appState.withLock { current in
            guard var updated = current,
                updated.sessionId == sessionId,
                updated.festivalState.festival.id == festivalId,
                updated.locationSyncRequestId == requestId
            else { return }

            updated.festivalState.replaceFloatLocations(with: response)
            current = updated
        }
        return response
    }
}

enum FetchLocationUseCaseKey: DependencyKey {
    static let liveValue: any FetchLocationUseCaseProtocol = FetchLocationUseCase()
}
