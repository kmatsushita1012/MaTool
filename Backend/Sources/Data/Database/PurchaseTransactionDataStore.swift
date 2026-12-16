/// Purchase transactions use storage-neutral predicates and records so repositories
/// do not construct database expressions or SDK values.
struct PurchaseTransactionCondition: Sendable {
    enum Predicate: Sendable {
        case exists([String])
        case absent([String])
        case equals([String], any Codable & Sendable)
        case isNull([String])
    }

    let predicates: [Predicate]

    init(_ predicates: [Predicate]) {
        self.predicates = predicates
    }
}

enum PurchaseTransactionOperation: Sendable {
    case put(record: any RecordProtocol, condition: PurchaseTransactionCondition?)
    case conditionCheck(keys: [String: String], condition: PurchaseTransactionCondition)
}

/// 金銭に関わる購入処理の原子性を維持する場合だけに限定した例外用 protocol です。
/// 使用禁止: 購入以外の処理から依存してはいけません。通常の保存・検索には `DataStore` を使ってください。
protocol LimitedMonetaryPurchaseTransactionDataStore: DataStore {
    func writeAtomically(_ operations: [PurchaseTransactionOperation]) async throws
}
