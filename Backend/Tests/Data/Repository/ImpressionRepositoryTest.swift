import Dependencies
import Foundation
import Shared
import Testing
@testable import Backend

struct ImpressionRepositoryTest {
    @Test("Impressionは既存の安定IDで保存され、同じIDの再報告では増えない")
    func recordIsIdempotentAndHasNoExpiry() async throws {
        var saved: ImpressionDBRecord?
        let dataStore = DataStoreMock(
            putHandler: { saved = try decodeFromEncodable($0, as: ImpressionDBRecord.self) },
            getHandler: { _, type in
                guard let saved else { return nil }
                return try JSONEncoder().encode(saved)
            }
        )
        let recordedAt = Date(timeIntervalSince1970: 1_700_000_000)

        try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            let repository = ImpressionRepository()
            try await repository.record(
                impressionId: "impression-1", storeId: "store-1", editionId: "edition-1",
                placement: .banner, recordedAt: recordedAt
            )
            try await repository.record(
                impressionId: "impression-1", storeId: "store-1", editionId: "edition-1",
                placement: .banner, recordedAt: recordedAt
            )
        }

        #expect(dataStore.putCallCount == 1)
        #expect(dataStore.lastTransaction == nil)
        #expect(saved?.pk == "STORE#store-1")
        #expect(saved?.sk == "IMPRESSION#impression-1")
        #expect(saved?.content.editionId == "edition-1")
        #expect(saved?.content.recordedAt == recordedAt)
    }

    @Test("年度実績の削除は指定Editionだけを通常のDataStore deleteで消す")
    func deleteRemovesOnlyRequestedEdition() async throws {
        let current = ImpressionDBRecord(
            ImpressionRecord(
                impressionId: "current", storeId: "store-1", editionId: "edition-current",
                placement: .banner, recordedAt: .now
            ))
        let otherEdition = ImpressionDBRecord(
            ImpressionRecord(
                impressionId: "other", storeId: "store-2", editionId: "edition-other",
                placement: .interstitial, recordedAt: .now
            ))
        var deleted: [[String: Codable]] = []
        let dataStore = DataStoreMock(
            deleteHandler: { deleted.append($0) },
            queryHandler: { _, _, _, _, _, _ in try JSONEncoder().encode([current, otherEdition]) }
        )

        try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await ImpressionRepository().delete(editionId: "edition-current")
        }

        #expect(deleted.count == 1)
        #expect(deleted.first?["pk"] as? String == "STORE#store-1")
        #expect(deleted.first?["sk"] as? String == "IMPRESSION#current")
        #expect(dataStore.deleteCallCount == 1)
    }
}
