import Dependencies
import Foundation
import Shared
import Testing
@testable import Backend

struct SponsorshipRepositoryTest {
    @Test("年度別協賛をEdition partitionからqueryする")
    func queryByEditionUsesSingleTableQuery() async throws {
        let sponsorship = makeSponsorship(ownerId: nil)
        var indexName: String?
        var conditions: [QueryCondition] = []
        let store = DataStoreMock(queryHandler: { index, keys, _, _, _, _ in
            indexName = index
            conditions = keys
            return try JSONEncoder().encode([
                Record(pk: "EDITION#edition-2026", sk: "SPONSORSHIP#opaque", content: sponsorship)
            ])
        })
        let repository = make(dataStore: store)

        #expect(try await repository.query(editionId: "edition-2026") == [sponsorship])
        #expect(indexName == nil)
        #expect(conditions.contains { isEquals($0, field: "pk", value: "EDITION#edition-2026") })
        #expect(conditions.contains { isBeginsWith($0, field: "sk", prefix: "SPONSORSHIP#") })
    }

    @Test("広告主資格はUSER partitionの参照レコードから取得する")
    func queryByOwnerUsesUserPartition() async throws {
        let sponsorship = makeSponsorship(ownerId: "owner-1")
        var conditions: [QueryCondition] = []
        let store = DataStoreMock(queryHandler: { _, keys, _, _, _, _ in
            conditions = keys
            return try JSONEncoder().encode([
                SponsorshipOwnerRecordFixture(
                    pk: "USER#owner-1",
                    sk: "SPONSORSHIP#edition-2026",
                    type: "SPONSORSHIPOWNERREFERENCE",
                    id: "owner-1#edition-2026#opaque-id",
                    content: sponsorship
                )
            ])
        })
        let repository = make(dataStore: store)

        #expect(try await repository.query(ownerId: "owner-1") == [sponsorship])
        #expect(conditions.contains { isEquals($0, field: "pk", value: "USER#owner-1") })
        #expect(conditions.contains { isBeginsWith($0, field: "sk", prefix: "SPONSORSHIP#") })
    }

    @Test("取引根拠から年度をまたぐ協賛を強整合queryする")
    func queryBySourceTransactionUsesPurchasePartition() async throws {
        let sponsorship = makeSponsorship(ownerId: nil)
        var conditions: [QueryCondition] = []
        let store = DataStoreMock(consistentQueryHandler: { _, keys, filters, limit, ascending, consistent, _ in
            conditions = keys
            #expect(filters.isEmpty)
            #expect(limit == nil)
            #expect(ascending)
            #expect(consistent)
            return try JSONEncoder().encode([
                SponsorshipSourceRecordFixture(
                    pk: "PURCHASESOURCE#private-transaction-id",
                    sk: "SPONSORSHIP#edition-2026#opaque-id",
                    type: "SPONSORSHIPSOURCEREFERENCE",
                    id: "private-transaction-id#edition-2026#opaque-id",
                    content: sponsorship
                )
            ])
        })
        let repository = make(dataStore: store)

        #expect(try await repository.query(sourceTransactionId: "private-transaction-id") == [sponsorship])
        #expect(conditions.contains { isEquals($0, field: "pk", value: "PURCHASESOURCE#private-transaction-id") })
        #expect(conditions.contains { isBeginsWith($0, field: "sk", prefix: "SPONSORSHIP#") })
    }

    @Test("協賛保存は通常DataStoreのputだけを使いGold/Platinumのowner参照を作る")
    func putUsesDataStoreAndCreatesPrivateOwnerReference() async throws {
        let sponsorship = makeSponsorship(ownerId: "owner-1")
        var saved: [Record<Sponsorship>] = []
        let store = DataStoreMock(putHandler: { item in
            saved.append(try decodeFromEncodable(item, as: Record<Sponsorship>.self))
        })
        let repository = make(dataStore: store)

        try await repository.put(sponsorship)

        #expect(saved.count == 3)
        #expect(saved[0].pk == "EDITION#edition-2026")
        #expect(saved[0].sk == "SPONSORSHIP#opaque-id")
        #expect(saved[1].pk == "USER#owner-1")
        #expect(saved[1].sk == "SPONSORSHIP#edition-2026")
        #expect(saved[2].pk == "PURCHASESOURCE#private-transaction-id")
        #expect(saved[2].sk == "SPONSORSHIP#edition-2026#opaque-id")
        #expect(store.putCallCount == 3)
    }

    @Test("Silverの保存には広告主参照を作らない")
    func silverHasNoOwnerReference() async throws {
        let sponsorship = makeSponsorship(ownerId: nil)
        var saved: [Record<Sponsorship>] = []
        let store = DataStoreMock(putHandler: { item in
            saved.append(try decodeFromEncodable(item, as: Record<Sponsorship>.self))
        })
        let repository = make(dataStore: store)

        try await repository.put(sponsorship)

        #expect(saved.count == 2)
        #expect(saved[0].pk == "EDITION#edition-2026")
        #expect(saved[1].pk == "PURCHASESOURCE#private-transaction-id")
    }
}

private extension SponsorshipRepositoryTest {
    func make(dataStore: DataStoreMock) -> SponsorshipRepository {
        withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            SponsorshipRepository()
        }
    }

    func isEquals(_ condition: QueryCondition, field: String, value: String) -> Bool {
        guard case let .equals(actualField, actualValue) = condition,
            let actualValue = actualValue as? String
        else { return false }
        return actualField == field && actualValue == value
    }

    func isBeginsWith(_ condition: QueryCondition, field: String, prefix: String) -> Bool {
        guard case let .beginsWith(actualField, actualPrefix) = condition else { return false }
        return actualField == field && actualPrefix == prefix
    }
}

private struct SponsorshipOwnerRecordFixture: Encodable {
    let pk: String
    let sk: String
    let type: String
    let id: String
    let content: Sponsorship
}

private struct SponsorshipSourceRecordFixture: Encodable {
    let pk: String
    let sk: String
    let type: String
    let id: String
    let content: Sponsorship
}

private func makeSponsorship(ownerId: String?) -> Sponsorship {
    Sponsorship(
        id: "opaque-id",
        editionId: "edition-2026",
        ownerId: ownerId,
        name: "Sponsor",
        plan: ownerId == nil ? .silver : .gold,
        grantedAt: Date(timeIntervalSince1970: 100),
        sourceTransactionIds: ["private-transaction-id"]
    )
}
