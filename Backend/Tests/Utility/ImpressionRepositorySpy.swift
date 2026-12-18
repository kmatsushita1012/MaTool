import Foundation
import Shared
@testable import Backend

actor ImpressionRepositorySpy: ImpressionRepositoryProtocol {
    private(set) var deletedEditionIDs: [Edition.ID] = []
    private var deletionFailures: Set<Edition.ID>

    init(deletionFailures: Set<Edition.ID> = []) {
        self.deletionFailures = deletionFailures
    }

    func record(
        impressionId: String,
        storeId: Store.ID,
        editionId: Edition.ID,
        placement: StoreAdPlacement,
        recordedAt: Date
    ) async throws {}

    func delete(editionId: Edition.ID) async throws {
        deletedEditionIDs.append(editionId)
        if deletionFailures.contains(editionId) { throw TestError.intentional }
    }

    func setDeletionFailure(_ editionId: Edition.ID, enabled: Bool) {
        if enabled {
            deletionFailures.insert(editionId)
        } else {
            deletionFailures.remove(editionId)
        }
    }
}
