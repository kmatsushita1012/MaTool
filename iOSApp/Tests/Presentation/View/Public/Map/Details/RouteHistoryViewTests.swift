import Shared
import Testing
@testable import iOSApp

struct RouteHistoryViewTests {
    @Test("履歴が空なら選択可能なグループも空になる")
    func emptyHistoryHasNoSelectableGroups() {
        let view = makeView(history: [])

        #expect(view.selectableHistory.isEmpty)
        #expect(view.shouldShowEmptyState(for: view.selectableHistory))
    }

    @Test("履歴の読み込み中は空状態を表示しない")
    func loadingHistoryDoesNotShowEmptyState() {
        let view = makeView(history: [], isLoading: true)

        #expect(!view.shouldShowEmptyState(for: view.selectableHistory))
    }

    @Test("編集中Routeを除いて年度グループが空になればグループを表示対象から除く")
    func excludingCurrentRouteRemovesEmptyGroup() {
        let entry = routeEntry(id: "current")
        let history = [
            EditionRouteGroup(edition: AppStateFixture.edition(), entries: [entry]),
            EditionRouteGroup(
                edition: Edition(id: "empty", festivalId: "festival", year: 2025),
                entries: []
            )
        ]
        let view = makeView(history: history, excludingRouteId: entry.id)

        #expect(view.selectableHistory.isEmpty)
    }

    @Test("選択候補がある年度だけ残し編集中Routeを除外する")
    func selectableHistoryKeepsOnlyAvailableEntries() {
        let currentEntry = routeEntry(id: "current")
        let sourceEntry = routeEntry(id: "source")
        let history = [
            EditionRouteGroup(
                edition: Edition(id: "empty", festivalId: "festival", year: 2025),
                entries: []
            ),
            EditionRouteGroup(
                edition: AppStateFixture.edition(),
                entries: [currentEntry, sourceEntry]
            )
        ]
        let view = makeView(history: history, excludingRouteId: currentEntry.id)

        #expect(view.selectableHistory.count == 1)
        #expect(view.selectableHistory[0].entries.map(\.id) == [sourceEntry.id])
    }

    private func makeView(
        history: [EditionRouteGroup],
        excludingRouteId: Route.ID? = nil,
        isLoading: Bool = false
    ) -> RouteHistoryView {
        RouteHistoryView(
            history: history,
            excludingRouteId: excludingRouteId,
            isLoading: isLoading,
            selected: { _ in }
        )
    }

    private func routeEntry(id: Route.ID) -> RouteEntry {
        RouteEntry(
            period: AppStateFixture.period(),
            route: AppStateFixture.route(id: id)
        )
    }
}
