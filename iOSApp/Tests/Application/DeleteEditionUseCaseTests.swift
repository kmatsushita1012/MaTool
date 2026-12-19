import ComposableArchitecture
import Shared
import Testing
@testable import iOSApp

struct DeleteEditionUseCaseTests {
    @Test("有効年度の削除後に起動データを再取得してEditionなしを反映する")
    func activeEditionDeletionReloadsAppState() async throws {
        let edition = AppStateFixture.edition()
        let originalState = AppStateFixture.state(
            periods: [AppStateFixture.period(edition: edition)],
            selectedDistrictId: "district",
            edition: edition
        )
        let appState = Shared<AppState?>(value: originalState)
        let pack = EditionPack(edition: edition, periods: originalState.festivalState.periods)
        let fetcher = EditionDataFetcherSpy(
            list: .init(editions: [edition], activeEditionId: edition.id),
            pack: pack,
            activeEdition: ActiveEdition(festivalId: edition.festivalId, editionId: edition.id)
        )
        let noActivePack = LaunchFestivalPack(
            festival: originalState.festivalState.festival,
            edition: nil,
            districts: originalState.festivalState.districts,
            periods: [],
            locations: [],
            checkpoints: [],
            hazardSections: []
        )
        let sceneFetcher = SignInSceneDataFetcherSpy(
            festivalPack: noActivePack,
            districtPack: LaunchDistrictPack(
                editionId: nil,
                performances: [],
                routes: [],
                points: [],
                passages: [],
                currentRouteId: nil
            )
        )
        let result = try await withDependencies {
            $0[EditionDataFetcherKey.self] = fetcher
            $0[SceneDataFetcherKey.self] = sceneFetcher
            $0[SceneSessionCoordinatorKey.self] = SceneSessionCoordinator()
        } operation: {
            try await DeleteEditionUseCase()(
                festivalID: edition.festivalId,
                year: edition.year,
                wasActive: true,
                appState: appState
            )
        }

        #expect(result == EditionDeletionResult(wasActive: true, appStateReloadError: nil))
        #expect(appState.withLock { $0?.festivalState.edition } == nil)
        #expect(appState.withLock { $0?.festivalState.periods } == [])
        #expect(await sceneFetcher.requestedResources().sorted() == ["district", "festival"])
        #expect(await fetcher.calls() == [.delete(edition.festivalId, edition.year)])
    }

    @Test("非有効年度の削除後も起動データを再取得して競合時の状態を反映する")
    func inactiveEditionDeletionReloadsAppState() async throws {
        let edition = AppStateFixture.edition(year: 2025)
        let currentEdition = AppStateFixture.edition()
        let nextEdition = Edition(id: "active-edition", festivalId: edition.festivalId, year: 2026)
        let appState = Shared<AppState?>(
            value: AppStateFixture.state(
                selectedDistrictId: nil,
                edition: currentEdition
            ))
        let fetcher = EditionDataFetcherSpy(
            list: .init(editions: [edition], activeEditionId: nil),
            pack: EditionPack(edition: edition, periods: []),
            activeEdition: ActiveEdition(festivalId: edition.festivalId, editionId: edition.id)
        )
        let sceneFetcher = SignInSceneDataFetcherSpy(
            festivalPack: LaunchFestivalPack(
                festival: AppStateFixture.festival(),
                edition: nextEdition,
                districts: [],
                periods: [],
                locations: [],
                checkpoints: [],
                hazardSections: []
            ),
            districtPack: LaunchDistrictPack(
                editionId: nextEdition.id,
                performances: [],
                routes: [],
                points: [],
                passages: [],
                currentRouteId: nil
            )
        )
        let result = try await withDependencies {
            $0[EditionDataFetcherKey.self] = fetcher
            $0[SceneDataFetcherKey.self] = sceneFetcher
            $0[SceneSessionCoordinatorKey.self] = SceneSessionCoordinator()
        } operation: {
            try await DeleteEditionUseCase()(
                festivalID: edition.festivalId,
                year: edition.year,
                wasActive: false,
                appState: appState
            )
        }

        #expect(result == EditionDeletionResult(wasActive: false, appStateReloadError: nil))
        #expect(appState.withLock { $0?.festivalState.edition?.id } == nextEdition.id)
        #expect(await sceneFetcher.requestedResources() == ["festival"])
        #expect(await fetcher.calls() == [.delete(edition.festivalId, edition.year)])
    }
}
