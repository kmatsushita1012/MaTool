import ComposableArchitecture
import Foundation
import Shared

func reloadCurrentSceneState(
    _ appState: Shared<AppState?>,
    using sceneDataFetcher: any SceneDataFetcherProtocol,
    sessionCoordinator: any SceneSessionCoordinatorProtocol,
    onlyIfFestivalMatches festivalID: Festival.ID? = nil
) async throws {
    let selection = appState.withLock {
        current -> (festivalID: Festival.ID, districtID: District.ID?, sessionID: UUID)? in
        guard let existing = current,
            festivalID == nil || existing.festivalState.festival.id == festivalID
        else { return nil }
        return (
            existing.festivalState.festival.id,
            existing.districtState?.districtId,
            existing.sessionId
        )
    }
    guard let selection else {
        if festivalID != nil { return }
        throw AppError.system(.unexpected("アプリの起動状態を更新できませんでした。"))
    }

    let requestID = await sessionCoordinator.beginSession()
    if let districtID = selection.districtID {
        let (festivalPack, districtPack) = try await fetchEditionConsistentLaunchPacks(
            districtID: districtID,
            using: sceneDataFetcher
        )
        guard festivalPack.districts.contains(where: { $0.id == districtID }) else {
            throw AppError.be(.notFound("選択中の地区が祭典に見つかりません。"))
        }
        guard await sessionCoordinator.isCurrent(requestID) else { throw CancellationError() }
        let didApply = appState.withLock { current -> Bool in
            guard current?.sessionId == selection.sessionID else { return false }
            current = AppState(
                festivalPack: festivalPack,
                districtPack: districtPack,
                districtId: districtID,
                sessionId: requestID
            )
            return true
        }
        guard didApply else { throw CancellationError() }
    } else {
        let festivalPack = try await sceneDataFetcher.launchFestival(festivalId: selection.festivalID)
        guard await sessionCoordinator.isCurrent(requestID) else { throw CancellationError() }
        let didApply = appState.withLock { current -> Bool in
            guard current?.sessionId == selection.sessionID else { return false }
            current = AppState(festivalPack: festivalPack, sessionId: requestID)
            return true
        }
        guard didApply else { throw CancellationError() }
    }
}
