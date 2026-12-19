import ComposableArchitecture
import Shared
import Testing
@testable import iOSApp

struct ReloadCurrentSceneStateTests {
    @Test("指定Festivalの起動データを再取得して有効Editionなしを反映する")
    func reloadsMatchingFestivalState() async throws {
        let edition = AppStateFixture.edition()
        let appState = Shared<AppState?>(
            value: AppStateFixture.state(
                selectedDistrictId: nil,
                edition: edition
            ))
        let fetcher = SignInSceneDataFetcherSpy(
            festivalPack: LaunchFestivalPack(
                festival: AppStateFixture.festival(),
                edition: nil,
                districts: [],
                periods: [],
                locations: [],
                checkpoints: [],
                hazardSections: []
            ),
            districtPack: LaunchDistrictPack(
                editionId: nil,
                performances: [],
                routes: [],
                points: [],
                passages: [],
                currentRouteId: nil
            )
        )

        try await reloadCurrentSceneState(
            appState,
            using: fetcher,
            sessionCoordinator: SceneSessionCoordinator(),
            onlyIfFestivalMatches: edition.festivalId
        )

        #expect(appState.withLock { $0?.festivalState.edition } == nil)
        #expect(await fetcher.requestedResources() == ["festival"])
    }
}
