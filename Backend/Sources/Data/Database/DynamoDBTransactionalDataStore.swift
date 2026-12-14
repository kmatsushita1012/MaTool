import AWSDynamoDB

typealias DynamoDBAttribute = DynamoDBClientTypes.AttributeValue

enum DynamoDBTransactionOperation: Sendable {
    case put(
        item: [String: DynamoDBAttribute],
        conditionExpression: String?,
        expressionAttributeNames: [String: String],
        expressionAttributeValues: [String: DynamoDBAttribute]
    )
    case update(
        keys: [String: DynamoDBAttribute],
        updateExpression: String,
        conditionExpression: String?,
        expressionAttributeNames: [String: String],
        expressionAttributeValues: [String: DynamoDBAttribute]
    )
    case conditionCheck(
        keys: [String: DynamoDBAttribute],
        conditionExpression: String,
        expressionAttributeNames: [String: String],
        expressionAttributeValues: [String: DynamoDBAttribute]
    )
}

protocol DynamoDBTransactionalDataStore: DataStore {
    func updateItem(
        keys: [String: DynamoDBAttribute],
        updateExpression: String,
        conditionExpression: String?,
        expressionAttributeNames: [String: String],
        expressionAttributeValues: [String: DynamoDBAttribute],
        returnAllNew: Bool
    ) async throws -> [String: DynamoDBAttribute]?

    func transactWrite(_ operations: [DynamoDBTransactionOperation]) async throws
}

enum DynamoDBContentUpdateError: Swift.Error, Equatable {
    case contentIsNotMap
    case updatedRecordUnavailable
}

extension DynamoDBTransactionalDataStore {
    func update<T: RecordProtocol>(_ record: T, changedFrom previousRecord: T) async throws -> T {
        let encoder = DynamoDBEncoder()
        let previousAttributes = try encoder.encode(previousRecord)
        let updatedAttributes = try encoder.encode(record)

        guard
            case let .m(previousContent)? = previousAttributes["content"],
            case let .m(updatedContent)? = updatedAttributes["content"],
            let pk = updatedAttributes["pk"],
            let sk = updatedAttributes["sk"]
        else {
            throw DynamoDBContentUpdateError.contentIsNotMap
        }

        let changedFields = updatedContent.keys
            .filter { previousContent[$0] != updatedContent[$0] }
            .sorted()
        guard !changedFields.isEmpty else { return record }

        var expressionAttributeNames = ["#pk": "pk", "#sk": "sk", "#content": "content"]
        var expressionAttributeValues: [String: DynamoDBAttribute] = [:]
        let assignments = changedFields.enumerated().map { index, field in
            let namePlaceholder = "#field\(index)"
            let valuePlaceholder = ":value\(index)"
            expressionAttributeNames[namePlaceholder] = field
            expressionAttributeValues[valuePlaceholder] = updatedContent[field]
            return "#content.\(namePlaceholder) = \(valuePlaceholder)"
        }

        guard let attributes = try await updateItem(
            keys: ["pk": pk, "sk": sk],
            updateExpression: "SET \(assignments.joined(separator: ", "))",
            conditionExpression: "attribute_exists(#pk) AND attribute_exists(#sk)",
            expressionAttributeNames: expressionAttributeNames,
            expressionAttributeValues: expressionAttributeValues,
            returnAllNew: true
        ) else {
            throw DynamoDBContentUpdateError.updatedRecordUnavailable
        }

        return try DynamoDBDecoder().decode(attributes, as: T.self)
    }
}
