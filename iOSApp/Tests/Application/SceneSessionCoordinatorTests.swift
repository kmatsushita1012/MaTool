import Foundation
import Testing
@testable import iOSApp

struct SceneSessionCoordinatorTests {
    @Test("新しいセッションを開始すると古いセッションを無効化する")
    func invalidatesPreviousSession() async {
        let coordinator = SceneSessionCoordinator()
        let first = await coordinator.beginSession()

        #expect(await coordinator.isCurrent(first))

        let second = await coordinator.beginSession()

        #expect(first != second)
        #expect(!(await coordinator.isCurrent(first)))
        #expect(await coordinator.isCurrent(second))
    }

    @Test("開始していない任意のセッションIDは常に無効")
    func rejectsUnknownSession() async {
        let coordinator = SceneSessionCoordinator()

        #expect(!(await coordinator.isCurrent(UUID())))
    }

    @Test("現在のIDが一致する場合にだけセッションを置き換える")
    func beginSessionIfCurrent() async {
        let coordinator = SceneSessionCoordinator()
        let first = await coordinator.beginSession()

        let second = await coordinator.beginSession(ifCurrent: first)

        #expect(second != nil)
        #expect(!(await coordinator.isCurrent(first)))
        if let second {
            #expect(await coordinator.isCurrent(second))
        } else {
            Issue.record("有効なセッションIDを置き換えませんでした")
        }
        #expect(await coordinator.beginSession(ifCurrent: first) == nil)
    }
}
