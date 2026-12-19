/// Storage-neutral predicates for conditional single-item writes.
struct DataStoreCondition: Sendable {
    indirect enum Predicate: Sendable {
        case all([Predicate])
        case any([Predicate])
        case exists([String])
        case absent([String])
        case isNull([String])
        case equals([String], any Codable & Sendable)
        case lessThanOrEqual([String], any Codable & Sendable)
    }

    let predicate: Predicate

    init(_ predicate: Predicate) {
        self.predicate = predicate
    }
}

struct DataStoreConditionUnsupportedError: Swift.Error {}
struct DataStoreConditionFailedError: Swift.Error {}
