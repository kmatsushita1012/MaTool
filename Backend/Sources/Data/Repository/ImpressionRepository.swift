import Dependencies
import Foundation
import Shared

enum ImpressionRepositoryKey: DependencyKey {
    static let liveValue: any ImpressionRepositoryProtocol = ImpressionRepository()
}

extension DependencyValues {
    var impressionRepository: any ImpressionRepositoryProtocol {
        get { self[ImpressionRepositoryKey.self] }
        set { self[ImpressionRepositoryKey.self] = newValue }
    }
}

protocol ImpressionRepositoryProtocol: Sendable {
    func record(
        impressionId: String,
        storeId: Store.ID,
        editionId: Edition.ID,
        placement: StoreAdPlacement,
        recordedAt: Date
    ) async throws
    func delete(editionId: Edition.ID) async throws
}

struct ImpressionRepository: ImpressionRepositoryProtocol {
    private let store: DataStore

    init() {
        @Dependency(\.dataStoreFactory) var storeFactory
        store = storeFactory()
    }

    func record(
        impressionId: String,
        storeId: Store.ID,
        editionId: Edition.ID,
        placement: StoreAdPlacement,
        recordedAt: Date
    ) async throws {
        let keys = ImpressionRecord.makeKeys(impressionId: impressionId, storeId: storeId)
        guard
            try await store.get(
                pk: keys.pk, sk: keys.sk, consistentRead: true, as: ImpressionDBRecord.self
            ) == nil
        else { return }
        try await store.put(
            ImpressionDBRecord(
                ImpressionRecord(
                    impressionId: impressionId,
                    storeId: storeId,
                    editionId: editionId,
                    placement: placement,
                    recordedAt: recordedAt
                )))
    }

    func delete(editionId: Edition.ID) async throws {
        let records = try await store.query(
            indexName: "index-TYPE",
            keyConditions: [.equals("type", ImpressionDBRecord.type)],
            filterConditions: [],
            limit: nil,
            ascending: true,
            as: ImpressionDBRecord.self
        )
        for record in records where record.content.editionId == editionId {
            try await store.delete(keys: ["pk": record.pk, "sk": record.sk])
        }
    }
}

struct ImpressionRecord: Entity, Identifiable {
    let impressionId: String
    let storeId: Store.ID
    let editionId: Edition.ID
    let placement: StoreAdPlacement
    let recordedAt: Date
    var id: String { impressionId }
}

struct ImpressionDBRecord: RecordProtocol {
    typealias Content = ImpressionRecord

    let pk: String
    let sk: String
    let type: String
    let content: ImpressionRecord

    init(_ content: ImpressionRecord) {
        let keys = ImpressionRecord.makeKeys(impressionId: content.impressionId, storeId: content.storeId)
        pk = keys.pk
        sk = keys.sk
        type = Self.type
        self.content = content
    }

    static let type = String(describing: ImpressionRecord.self).uppercased()
}

extension ImpressionRecord {
    static func makeKeys(impressionId: String, storeId: Store.ID) -> (pk: String, sk: String) {
        ("STORE#\(storeId)", "IMPRESSION#\(impressionId)")
    }
}
