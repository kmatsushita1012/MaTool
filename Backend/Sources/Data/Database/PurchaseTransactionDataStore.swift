import AWSDynamoDB

typealias DynamoDBAttribute = DynamoDBClientTypes.AttributeValue

enum PurchaseTransactionOperation: Sendable {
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

/// 購入処理のうち、金銭取引の原子性を保つ必要がある箇所に限って使います。
/// 購入処理以外でこの protocol を利用してはいけません。通常の保存・検索は `DataStore` を使います。
protocol PurchaseTransactionDataStore: DataStore {
    func updateItem(
        keys: [String: DynamoDBAttribute],
        updateExpression: String,
        conditionExpression: String?,
        expressionAttributeNames: [String: String],
        expressionAttributeValues: [String: DynamoDBAttribute],
        returnAllNew: Bool
    ) async throws -> [String: DynamoDBAttribute]?

    func transactWrite(_ operations: [PurchaseTransactionOperation]) async throws
}
