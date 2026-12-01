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
    }
}
