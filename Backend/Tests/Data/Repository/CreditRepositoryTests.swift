import Dependencies
import Foundation
import Shared
import Testing
@testable import Backend

struct CreditRepositoryTests {
    @Test("店舗残高はSTOREキーの強整合読み取りで取得する")
    func getCreditAccountByStoreKey() async throws {
        let account = CreditAccount(storeId: "store-1", balance: 27)
        var observed: [String: Codable] = [:]
        let dataStore = DataStoreMock(getHandler: { keys, _ in
            observed = keys
            return try encodeForDataStore(Record(pk: "STORE#store-1", sk: "CREDIT", content: account))
        })

        let loaded = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await CreditRepository().get(storeId: "store-1")
        }

        #expect(loaded?.balance == 27)
        #expect(loaded?.storeId == "store-1")
        #expect(observed["pk"] as? String == "STORE#store-1")
        #expect(observed["sk"] as? String == "CREDIT")
        #expect(dataStore.getCallCount == 1)
    }

    @Test("残高レコードが存在しない場合はnilを返す")
    func missingCreditAccountReturnsNil() async throws {
        let store = DataStoreMock(getHandler: { _, _ in nil })
        let loaded = try await withDependencies {
            $0.dataStoreFactory = { store }
        } operation: {
            try await CreditRepository().get(storeId: "unknown")
        }
        #expect(loaded == nil)
    }

}
