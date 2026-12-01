import Dependencies
import Foundation
import Shared
import Testing
@testable import Backend

struct SponsorshipRepositoryTest {
    @Test("SponsorshipRepositoryはEditionのSPONSORSHIPレコードを取得する")
    func queryUsesEditionPartition() async throws {
        let sponsorship = Sponsorship(
            id: "opaque-id", editionId: "edition-1", ownerId: "owner-1",
            name: "Sponsor", plan: .platinum, grantedAt: .now
        )
        var queryArguments: (String?, [QueryCondition], [FilterCondition], Int?, Bool)?
        let dataStore = DataStoreMock(queryHandler: { indexName, keyConditions, filters, limit, ascending, _ in
            queryArguments = (indexName, keyConditions, filters, limit, ascending)
            return try JSONEncoder().encode([Record(
                pk: "EDITION#edition-1", sk: "SPONSORSHIP#opaque-id", content: sponsorship
            )])
        })

        let result = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await SponsorshipRepository().query(editionId: "edition-1")
        }

        #expect(result == [sponsorship])
        #expect(queryArguments?.0 == nil)
        #expect(queryArguments?.1.count == 2)
        #expect(queryArguments?.3 == nil)
        #expect(queryArguments?.4 == true)
        #expect(dataStore.lastQueryConsistentRead == true)
        #expect(queryArguments?.1.contains(where: { isEquals($0, field: "pk", value: "EDITION#edition-1") }) == true)
        #expect(queryArguments?.1.contains(where: { isBeginsWith($0, field: "sk", prefix: "SPONSORSHIP#") }) == true)
    }

    @Test("ownerId検索は広告主参照のパーティションを強整合で取得する")
    func queryUsesOwnerPartition() async throws {
        let sponsorship = makeSponsorship()
        var queryArguments: (String?, [QueryCondition], [FilterCondition], Int?, Bool)?
        let dataStore = DataStoreMock(queryHandler: { indexName, keyConditions, filters, limit, ascending, _ in
            queryArguments = (indexName, keyConditions, filters, limit, ascending)
            return try JSONEncoder().encode([SponsorshipOwnerRecordFixture(
                ownerId: "owner-1", sponsorship: sponsorship
            )])
        })

        let result = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await SponsorshipRepository().query(ownerId: "owner-1")
        }

        #expect(result == [sponsorship])
        #expect(queryArguments?.0 == nil)
        #expect(queryArguments?.1.contains(where: { isEquals($0, field: "pk", value: "USER#owner-1") }) == true)
        #expect(queryArguments?.1.contains(where: { isBeginsWith($0, field: "sk", prefix: "SPONSORSHIP#") }) == true)
        #expect(queryArguments?.2.isEmpty == true)
        #expect(queryArguments?.3 == nil)
        #expect(queryArguments?.4 == true)
        #expect(dataStore.lastQueryConsistentRead == true)
    }

    @Test("putはEditionレコードとowner参照をDataStoreへ保存する")
    func putWritesEditionAndOwnerRecords() async throws {
        let sponsorship = makeSponsorship()
        var savedRecords: [Record<Sponsorship>] = []
        let dataStore = DataStoreMock(putHandler: { item in
            savedRecords.append(try decodeFromEncodable(item, as: Record<Sponsorship>.self))
        })

        try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await SponsorshipRepository().put(sponsorship)
        }

        #expect(dataStore.putCallCount == 2)
        #expect(savedRecords.count == 2)
        #expect(savedRecords[0].pk == "EDITION#edition-1")
        #expect(savedRecords[0].sk == "SPONSORSHIP#sponsorship-1")
        #expect(savedRecords[0].content == sponsorship)
        #expect(savedRecords[1].pk == "USER#owner-1")
        #expect(savedRecords[1].sk == "SPONSORSHIP#edition-1")
        #expect(savedRecords[1].type == "SPONSORSHIPOWNERREFERENCE")
        #expect(savedRecords[1].content == sponsorship)
    }

    @Test("ownerIdがnilのputはEditionレコードだけを保存する")
    func putWithoutOwnerWritesOnlyEditionRecord() async throws {
        let sponsorship = Sponsorship(
            id: "sponsorship-1", editionId: "edition-1", ownerId: nil,
            name: "Sponsor", plan: .gold, grantedAt: .now
        )
        var savedRecords: [Record<Sponsorship>] = []
        let dataStore = DataStoreMock(putHandler: { item in
            savedRecords.append(try decodeFromEncodable(item, as: Record<Sponsorship>.self))
        })

        try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await SponsorshipRepository().put(sponsorship)
        }

        #expect(dataStore.putCallCount == 1)
        #expect(savedRecords.map(\.pk) == ["EDITION#edition-1"])
        #expect(savedRecords.map(\.sk) == ["SPONSORSHIP#sponsorship-1"])
    }

    @Test("DependencyValuesからSponsorshipRepositoryを取得できる")
    func dependencyValueProvidesLiveRepository() async throws {
        let sponsorship = makeSponsorship()
        let dataStore = DataStoreMock(queryHandler: { _, _, _, _, _, _ in
            try JSONEncoder().encode([SponsorshipOwnerRecordFixture(
                ownerId: "owner-1", sponsorship: sponsorship
            )])
        })
        let repository = withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            SponsorshipRepository()
        }

        let result = try await withDependencies {
            $0.sponsorshipRepository = repository
        } operation: {
            @Dependency(\.sponsorshipRepository) var repository
            return try await repository.query(ownerId: "owner-1")
        }

        #expect(result == [sponsorship])
        #expect(dataStore.queryCallCount == 1)
    }
}

private struct SponsorshipOwnerRecordFixture: Encodable {
    let pk: String
    let sk: String
    let type: String
    let id: String
    let content: Sponsorship

    init(ownerId: String, sponsorship: Sponsorship) {
        pk = "USER#\(ownerId)"
        sk = "SPONSORSHIP#\(sponsorship.editionId)"
        type = "SPONSORSHIPOWNERREFERENCE"
        id = "\(ownerId)#\(sponsorship.editionId)#\(sponsorship.id)"
        content = sponsorship
    }
}

private extension SponsorshipRepositoryTest {
    func makeSponsorship() -> Sponsorship {
        Sponsorship(
            id: "sponsorship-1", editionId: "edition-1", ownerId: "owner-1",
            name: "Sponsor", plan: .platinum, grantedAt: .now
        )
    }

    func isEquals(_ condition: QueryCondition, field: String, value: String) -> Bool {
        guard case let .equals(actualField, actualValue) = condition,
              let actualValue = actualValue as? String else { return false }
        return actualField == field && actualValue == value
    }

    func isBeginsWith(_ condition: QueryCondition, field: String, prefix: String) -> Bool {
        guard case let .beginsWith(actualField, actualPrefix) = condition else { return false }
        return actualField == field && actualPrefix == prefix
    }
}
