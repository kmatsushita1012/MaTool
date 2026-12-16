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

/// 金銭に関わる購入 transaction の原子性を維持する場合だけに限定した例外用 protocol です。
/// 使用禁止: 金銭取引の購入処理以外から依存してはいけません。通常の保存・検索には `DataStore` を使ってください。
protocol LimitedMonetaryPurchaseTransactionDataStore: DataStore {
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
