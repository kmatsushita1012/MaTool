import ComposableArchitecture
import Dependencies
import Shared

struct EditionDeletionResult: Equatable, Sendable {
    let wasActive: Bool
    let appStateReloadError: AppError?
}

protocol DeleteEditionUseCaseProtocol: Sendable {
    func callAsFunction(
        festivalID: Festival.ID,
        year: Int,
        wasActive: Bool,
        appState: Shared<AppState?>
    ) async throws -> EditionDeletionResult
}

struct DeleteEditionUseCase: DeleteEditionUseCaseProtocol {
    @Dependency(EditionDataFetcherKey.self) private var editionDataFetcher
    @Dependency(SceneDataFetcherKey.self) private var sceneDataFetcher
    @Dependency(SceneSessionCoordinatorKey.self) private var sessionCoordinator

    func callAsFunction(
        festivalID: Festival.ID,
        year: Int,
        wasActive: Bool,
        appState: Shared<AppState?>
    ) async throws -> EditionDeletionResult {
        try await editionDataFetcher.delete(festivalID: festivalID, year: year)

        do {
            try await reloadCurrentSceneState(
                appState,
                using: sceneDataFetcher,
                sessionCoordinator: sessionCoordinator,
                onlyIfFestivalMatches: festivalID
            )
            return EditionDeletionResult(wasActive: wasActive, appStateReloadError: nil)
        } catch {
            return EditionDeletionResult(wasActive: wasActive, appStateReloadError: error.asAppError)
        }
    }
}

enum DeleteEditionUseCaseKey: DependencyKey {
    static let liveValue: any DeleteEditionUseCaseProtocol = DeleteEditionUseCase()
}
