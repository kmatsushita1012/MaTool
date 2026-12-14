import AWSDynamoDB
import Shared
import Testing
@testable import Backend

struct DynamoDBTransactionalDataStoreTests {
    @Test
    func updateWritesOnlyChangedContentFieldsAndReturnsSavedRecord() async throws {
        let previous = makeRecord(isActive: true)
        let updated = makeRecord(isActive: false)
        let store = DataStoreMock(updateItemHandler: { keys, expression, condition, names, values, returnAllNew in
            #expect(keys["pk"] == .s("FESTIVAL#festival-1"))
            #expect(keys["sk"] == .s("DISTRICT#district-1"))
            #expect(expression == "SET #content.#field0 = :value0")
            #expect(condition == "attribute_exists(#pk) AND attribute_exists(#sk)")
            #expect(names["#content"] == "content")
            #expect(names["#field0"] == "is_active")
            if case .bool(false)? = values[":value0"] {} else { Issue.record("is_active should be persisted as false") }
            #expect(values.count == 1)
            #expect(returnAllNew)
            return try DynamoDBEncoder().encode(updated)
        })

        let result = try await store.update(updated, changedFrom: previous)

        #expect(result == updated)
    }

    @Test
    func updateSkipsDataStoreWhenContentHasNoChanges() async throws {
        let record = makeRecord(isActive: true)
        let store = DataStoreMock()

        let result = try await store.update(record, changedFrom: record)

        #expect(result == record)
    }

    @Test
    func updateFailsWhenUpdatedAttributesAreMissing() async {
        let previous = makeRecord(isActive: true)
        let updated = makeRecord(isActive: false)
        let store = DataStoreMock(updateItemHandler: { _, _, _, _, _, _ in nil })

        await #expect(throws: DynamoDBContentUpdateError.updatedRecordUnavailable) {
            try await store.update(updated, changedFrom: previous)
        }
    }

    @Test
    func updateRejectsRecordsWhoseContentIsNotAMap() async {
        let previous = StringContentRecord(pk: "PK", sk: "SK", type: "STRING", content: "old")
        let updated = StringContentRecord(pk: "PK", sk: "SK", type: "STRING", content: "new")
        let store = DataStoreMock()

        await #expect(throws: DynamoDBContentUpdateError.contentIsNotMap) {
            try await store.update(updated, changedFrom: previous)
        }
    }

    private func makeRecord(isActive: Bool) -> Record<District> {
        Record(
            pk: "FESTIVAL#festival-1",
            sk: "DISTRICT#district-1",
            content: District(
                id: "district-1",
                name: "District",
                festivalId: "festival-1",
                isActive: isActive
            )
        )
    }
}

private struct StringContentRecord: RecordProtocol {
    let pk: String
    let sk: String
    let type: String
    let content: String
}
