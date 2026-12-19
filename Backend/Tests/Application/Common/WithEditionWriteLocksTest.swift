import Shared
import Testing
@testable import Backend

struct WithEditionWriteLocksTest {
    @Test("Editionを安定順でロックし逆順で解放する")
    func acquiresUniqueEditionsInStableOrder() async throws {
        let first = Edition(id: "edition-a", festivalId: "festival", year: 2026)
        let second = Edition(id: "edition-b", festivalId: "festival", year: 2027)
        let repository = EditionRepositorySpy()

        let result = try await withEditionWriteLocks(
            editions: [second, first, first],
            editionRepository: repository
        ) {
            "completed"
        }

        #expect(result == "completed")
        #expect(repository.acquiredLocks.map(\.editionId) == [first.id, second.id])
        #expect(repository.releasedLocks.map(\.editionId) == [second.id, first.id])
    }

    @Test("処理失敗時も取得済みEditionのロックを解放する")
    func releasesLocksWhenOperationFails() async {
        let edition = Edition(id: "edition-a", festivalId: "festival", year: 2026)
        let repository = EditionRepositorySpy()

        await #expect(throws: TestError.intentional) {
            try await withEditionWriteLocks(editions: [edition], editionRepository: repository) {
                throw TestError.intentional
            }
        }

        #expect(repository.acquiredLocks.map(\.editionId) == [edition.id])
        #expect(repository.releasedLocks.map(\.editionId) == [edition.id])
    }
}
