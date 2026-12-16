import Dependencies
import Foundation
import Shared

enum CreditRepositoryKey: DependencyKey {
    static let liveValue: any CreditRepositoryProtocol = CreditRepository()
}

extension DependencyValues {
    var creditRepository: any CreditRepositoryProtocol {
        get { self[CreditRepositoryKey.self] }
        set { self[CreditRepositoryKey.self] = newValue }
    }
}

protocol CreditRepositoryProtocol: Sendable {
    func get(storeId: Store.ID) async throws -> CreditAccount?
}

struct CreditRepository: CreditRepositoryProtocol {
    private let store: DataStore

    init() {
        @Dependency(\.dataStoreFactory) var storeFactory
        store = storeFactory()
    }

    func get(storeId: Store.ID) async throws -> CreditAccount? {
        try await store.get(pk: "STORE#\(storeId)", sk: "CREDIT", consistentRead: true, as: CreditRecord.self)?.content
    }

}

private typealias CreditRecord = Record<CreditAccount>
