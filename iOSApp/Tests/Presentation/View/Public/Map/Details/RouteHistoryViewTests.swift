import Shared
import Testing
@testable import iOSApp

struct RouteHistoryViewTests {
    @Test("履歴が空なら空状態を表示する")
    func emptyHistoryShowsEmptyState() {
        let view = makeView(history: [])

        #expect(view.shouldShowEmptyState)
    }

    @Test("履歴の読み込み中は空状態を表示しない")
    func loadingHistoryDoesNotShowEmptyState() {
        let view = makeView(history: [], isLoading: true)

        #expect(!view.shouldShowEmptyState)
    }

    private func makeView(
        history: [EditionRouteGroup],
        isLoading: Bool = false
    ) -> RouteHistoryView {
        RouteHistoryView(
            history: history,
            isLoading: isLoading,
            selected: { _ in }
        )
    }
}
