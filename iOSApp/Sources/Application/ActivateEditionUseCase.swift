import ComposableArchitecture
import Dependencies
import Foundation
import Shared

struct EditionActivationResult: Equatable, Sendable {
    let activeEdition: ActiveEdition
    let appStateReloadError: AppError?
}

protocol ActivateEditionUseCaseProtocol: Sendable {
    func callAsFunction(
        festivalID: Festival.ID,
        editionID: Edition.ID,
        appState: Shared<AppState?>
    ) async throws -> EditionActivationResult
}

struct ActivateEditionUseCase: ActivateEditionUseCaseProtocol {
    @Dependency(EditionDataFetcherKey.self) private var editionDataFetcher
    @Dependency(SceneDataFetcherKey.self) private var sceneDataFetcher
    @Dependency(SceneSessionCoordinatorKey.self) private var sessionCoordinator

    func callAsFunction(
        festivalID: Festival.ID,
        editionID: Edition.ID,
        appState: Shared<AppState?>
    ) async throws -> EditionActivationResult {
        let activeEdition = try await editionDataFetcher.activate(
            festivalID: festivalID,
            editionID: editionID
        )

        do {
            try await reloadCurrentSceneState(
                appState,
                using: sceneDataFetcher,
                sessionCoordinator: sessionCoordinator
            )
            return EditionActivationResult(activeEdition: activeEdition, appStateReloadError: nil)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return EditionActivationResult(
                activeEdition: activeEdition,
                appStateReloadError: error.asAppError
            )
        }
    }

}

enum ActivateEditionUseCaseKey: DependencyKey {
    static let liveValue: any ActivateEditionUseCaseProtocol = ActivateEditionUseCase()
}
