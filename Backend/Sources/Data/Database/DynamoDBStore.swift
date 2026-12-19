//
//  DynamoDBStore.swift
//  MaTool
//
//  Created by 松下和也 on 2025/11/13.
//

@preconcurrency import AWSDynamoDB

fileprivate typealias AttributeValue = DynamoDBClientTypes.AttributeValue

// MARK: - DynamoDBStore
struct DynamoDBStore: LimitedMonetaryPurchaseTransactionDataStore {
    private static let defaultRegion = "ap-northeast-1"
    private static let sharedClient: DynamoDBClient = {
        do {
            return try DynamoDBClient(region: defaultRegion)
        } catch {
            fatalError("DynamoDBClient could not be initialized: \(error)")
        }
    }()

    private let client: DynamoDBClient
    private let tableName: String
    private let encoder = DynamoDBEncoder()
    private let decoder = DynamoDBDecoder()

    init(region: String = Self.defaultRegion, tableName: String, endpoint: String? = nil) throws {
        if let endpoint {
            var config = try DynamoDBClient.DynamoDBClientConfig(region: region)
            config.endpoint = endpoint
            self.client = DynamoDBClient(config: config)
        } else if region == Self.defaultRegion {
            self.client = Self.sharedClient
        } else {
            self.client = try DynamoDBClient(region: region)
        }
        self.tableName = tableName
    }

    // MARK: put
    func put<R: RecordProtocol>(_ record: R) async throws {
        let attrs = try encoder.encode(record)
        let input = PutItemInput(item: attrs, tableName: tableName)
        let _ = try await client.putItem(input: input)
    }

    func put<R: RecordProtocol>(_ record: R, condition: DataStoreCondition) async throws {
        let attrs = try encoder.encode(record)
        let (conditionExpression, names, values) = try makeCondition(condition)
        let input = PutItemInput(
            conditionExpression: conditionExpression,
            expressionAttributeNames: names.isEmpty ? nil : names,
            expressionAttributeValues: values.isEmpty ? nil : values,
            item: attrs,
            tableName: tableName
        )
        do {
            let _ = try await client.putItem(input: input)
        } catch {
            throw conditionalWriteError(error)
        }
    }

    // MARK: get
    func get<T: RecordProtocol>(keys: [String: Codable], as type: T.Type) async throws -> T? {
        try await get(keys: keys, consistentRead: false, as: type)
    }

    func get<T: RecordProtocol>(keys: [String: Codable], consistentRead: Bool, as type: T.Type) async throws -> T? {
        let key = try keys.toExpression()
        let input = GetItemInput(
            consistentRead: consistentRead,
            key: key,
            tableName: tableName
        )

        let output = try await client.getItem(input: input)
        guard let item = output.item else { return nil }
        return try decoder.decode(item, as: T.self)
    }

    // MARK: delete
    func delete(keys: [String: Codable]) async throws {
        let key = try keys.toExpression()
        let input = DeleteItemInput(key: key, tableName: tableName)
        let _ = try await client.deleteItem(input: input)
    }

    func delete(keys: [String: Codable], condition: DataStoreCondition) async throws {
        let key = try keys.toExpression()
        let (conditionExpression, names, values) = try makeCondition(condition)
        let input = DeleteItemInput(
            conditionExpression: conditionExpression,
            expressionAttributeNames: names.isEmpty ? nil : names,
            expressionAttributeValues: values.isEmpty ? nil : values,
            key: key,
            tableName: tableName
        )
        do {
            let _ = try await client.deleteItem(input: input)
        } catch {
            throw conditionalWriteError(error)
        }
    }

    // MARK: scan
    func scan<T: RecordProtocol>(_ type: T.Type, ignoreDecodeError: Bool) async throws -> [T] {
        var records: [T] = []
        var exclusiveStartKey: [String: AttributeValue]?

        repeat {
            let input = ScanInput(
                exclusiveStartKey: exclusiveStartKey,
                tableName: tableName
            )
            let output = try await client.scan(input: input)
            let items = output.items ?? []

            if ignoreDecodeError {
                records.append(contentsOf: items.compactMap { try? decoder.decode($0, as: T.self) })
            } else {
                records.append(contentsOf: try items.map { try decoder.decode($0, as: T.self) })
            }

            exclusiveStartKey = output.lastEvaluatedKey
        } while !(exclusiveStartKey?.isEmpty ?? true)

        return records
    }

    // MARK: query
    func query<T: RecordProtocol>(
        indexName: String? = nil,
        keyConditions: [QueryCondition],
        filterConditions: [FilterCondition] = [],
        limit: Int? = nil,
        ascending: Bool = true,
        as type: T.Type
    ) async throws -> [T] {
        try await query(
            indexName: indexName,
            keyConditions: keyConditions,
            filterConditions: filterConditions,
            limit: limit,
            ascending: ascending,
            consistentRead: false,
            as: type
        )
    }

    func query<T: RecordProtocol>(
        indexName: String? = nil,
        keyConditions: [QueryCondition],
        filterConditions: [FilterCondition] = [],
        limit: Int? = nil,
        ascending: Bool = true,
        consistentRead: Bool,
        as type: T.Type
    ) async throws -> [T] {
        guard indexName == nil || !consistentRead else {
            throw Error.internalServerError("GSI Query では ConsistentRead を利用できません。")
        }

        precondition(!keyConditions.isEmpty, "KeyCondition must not be empty")
        guard limit != 0 else { return [] }

        var keyExprs: [String] = []
        var filterExprs: [String] = []

        var expressionNames: [String: String] = [:]
        var expressionValues: [String: AttributeValue] = [:]

        // KeyConditionExpression
        for condition in keyConditions {
            let (expr, names, values) = try condition.toExpression()
            keyExprs.append(expr)
            expressionNames.merge(names) { $1 }
            expressionValues.merge(values) { $1 }
        }

        let keyConditionExpression = keyExprs.joined(separator: " AND ")

        // FilterExpression
        if !filterConditions.isEmpty {
            for filter in filterConditions {
                let (expr, names, values) = try filter.toExpression()
                filterExprs.append(expr)
                expressionNames.merge(names) { $1 }
                expressionValues.merge(values) { $1 }
            }
        }
        let filterExpression = filterExprs.isEmpty ? nil : filterExprs.joined(separator: " AND ")
        var records: [T] = []
        var exclusiveStartKey: [String: AttributeValue]?

        repeat {
            var input = QueryInput(
                exclusiveStartKey: exclusiveStartKey,
                expressionAttributeNames: expressionNames,
                expressionAttributeValues: expressionValues,
                filterExpression: filterExpression,
                indexName: indexName,
                keyConditionExpression: keyConditionExpression,
                tableName: tableName
            )

            input.scanIndexForward = ascending
            input.consistentRead = consistentRead
            if let limit {
                input.limit = limit - records.count
            }

            let output = try await client.query(input: input)
            records.append(contentsOf: try (output.items ?? []).map { try decoder.decode($0, as: T.self) })

            if let limit, records.count >= limit {
                return Array(records.prefix(limit))
            }

            exclusiveStartKey = output.lastEvaluatedKey
        } while !(exclusiveStartKey?.isEmpty ?? true)

        return records
    }

    func writeAtomically(_ operations: [PurchaseTransactionOperation]) async throws {
        let items = try operations.map { operation -> DynamoDBClientTypes.TransactWriteItem in
            switch operation {
            case let .put(record, condition):
                let (conditionExpression, names, values): (String?, [String: String], [String: AttributeValue])
                if let condition {
                    (conditionExpression, names, values) = try makeCondition(condition)
                } else {
                    (conditionExpression, names, values) = (nil, [:], [:])
                }
                var transactionItem = DynamoDBClientTypes.TransactWriteItem()
                transactionItem.put = .init(
                    conditionExpression: conditionExpression,
                    expressionAttributeNames: names.isEmpty ? nil : names,
                    expressionAttributeValues: values.isEmpty ? nil : values,
                    item: try encoder.encode(record),
                    tableName: tableName
                )
                return transactionItem
            case let .conditionCheck(keys, condition):
                let (conditionExpression, names, values) = try makeCondition(condition)
                var transactionItem = DynamoDBClientTypes.TransactWriteItem()
                transactionItem.conditionCheck = .init(
                    conditionExpression: conditionExpression,
                    expressionAttributeNames: names.isEmpty ? nil : names,
                    expressionAttributeValues: values.isEmpty ? nil : values,
                    key: try keys.mapValues { try encoder.encodeKey($0) },
                    tableName: tableName
                )
                return transactionItem
            }
        }
        _ = try await client.transactWriteItems(input: .init(transactItems: items))
    }

    private func makeCondition(
        _ condition: PurchaseTransactionCondition
    ) throws -> (String?, [String: String], [String: AttributeValue]) {
        var names: [String: String] = [:]
        var values: [String: AttributeValue] = [:]
        var expressions: [String] = []

        for (predicateIndex, predicate) in condition.predicates.enumerated() {
            let path: [String]
            switch predicate {
            case let .exists(fieldPath), let .absent(fieldPath), let .equals(fieldPath, _), let .isNull(fieldPath):
                path = fieldPath
            }
            let expressionPath = path.enumerated().map { pathIndex, field in
                let alias = "#p\(predicateIndex)_\(pathIndex)"
                names[alias] = field.toSnakeCase()
                return alias
            }.joined(separator: ".")

            switch predicate {
            case .exists:
                expressions.append("attribute_exists(\(expressionPath))")
            case .absent:
                expressions.append("attribute_not_exists(\(expressionPath))")
            case let .equals(_, value):
                let valueAlias = ":v\(predicateIndex)"
                values[valueAlias] = try encoder.encodeValue(value)
                expressions.append("\(expressionPath) = \(valueAlias)")
            case .isNull:
                values[":nullType"] = try encoder.encodeValue("NULL")
                expressions.append("attribute_type(\(expressionPath), :nullType)")
            }
        }

        return (expressions.isEmpty ? nil : expressions.joined(separator: " AND "), names, values)
    }

    private func makeCondition(
        _ condition: DataStoreCondition
    ) throws -> (String?, [String: String], [String: AttributeValue]) {
        var names: [String: String] = [:]
        var values: [String: AttributeValue] = [:]
        var nextIndex = 0

        func makeExpression(_ predicate: DataStoreCondition.Predicate) throws -> String {
            switch predicate {
            case let .all(predicates):
                return try predicates.map { "(\(try makeExpression($0)))" }.joined(separator: " AND ")
            case let .any(predicates):
                return try predicates.map { "(\(try makeExpression($0)))" }.joined(separator: " OR ")
            case let .exists(path), let .absent(path), let .isNull(path), let .equals(path, _),
                let .lessThanOrEqual(path, _):
                let index = nextIndex
                nextIndex += 1
                let expressionPath = path.enumerated().map { pathIndex, field in
                    let alias = "#c\(index)_\(pathIndex)"
                    names[alias] = field.toSnakeCase()
                    return alias
                }.joined(separator: ".")

                switch predicate {
                case .exists:
                    return "attribute_exists(\(expressionPath))"
                case .absent:
                    return "attribute_not_exists(\(expressionPath))"
                case .isNull:
                    let valueAlias = ":c\(index)"
                    values[valueAlias] = try encoder.encodeValue("NULL")
                    return "attribute_type(\(expressionPath), \(valueAlias))"
                case let .equals(_, value):
                    let valueAlias = ":c\(index)"
                    values[valueAlias] = try encoder.encodeValue(value)
                    return "\(expressionPath) = \(valueAlias)"
                case let .lessThanOrEqual(_, value):
                    let valueAlias = ":c\(index)"
                    values[valueAlias] = try encoder.encodeValue(value)
                    return "\(expressionPath) <= \(valueAlias)"
                case .all(_), .any(_):
                    preconditionFailure("Handled above")
                }
            }
        }

        return (try makeExpression(condition.predicate), names, values)
    }

    private func conditionalWriteError(_ error: any Swift.Error) -> any Swift.Error {
        let description = String(reflecting: error).lowercased()
        if description.contains("conditionalcheckfailed") {
            return DataStoreConditionFailedError()
        }
        return error
    }

    static func make(tableName: String) -> DynamoDBStore {
        guard let store = try? DynamoDBStore(tableName: tableName) else {
            fatalError("DynamoDBStore could not be initialized.")
        }
        return store
    }
}

private extension String {
    func toSnakeCase() -> String {
        var result = ""
        for character in self {
            if character.isUppercase {
                result.append("_")
                result.append(character.lowercased())
            } else {
                result.append(character)
            }
        }
        return result
    }
}

// MARK: - QueryCondition +
fileprivate extension QueryCondition {
    func toExpression() throws -> (
        expr: String,
        names: [String: String],
        values: [String: AttributeValue]
    ) {
        let encoder = DynamoDBEncoder()

        switch self {
        case .equals(let field, let value):
            return (
                "#\(field) = :\(field)",
                ["#\(field)": field],
                [":\(field)": try encoder.encodeKey(value)]
            )

        case .beginsWith(let field, let prefix):
            return (
                "begins_with(#\(field), :\(field))",
                ["#\(field)": field],
                [":\(field)": try encoder.encodeKey(prefix)]
            )

        case .between(let field, let lower, let upper):
            return (
                "#\(field) BETWEEN :\(field)_l AND :\(field)_u",
                ["#\(field)": field],
                [
                    ":\(field)_l": try encoder.encodeKey(lower),
                    ":\(field)_u": try encoder.encodeKey(upper)
                ]
            )
        }
    }
}

// MARK: - FilterCondition +
fileprivate extension FilterCondition {
    func toExpression() throws -> (
        expr: String,
        names: [String: String],
        values: [String: AttributeValue]
    ) {
        let encoder = DynamoDBEncoder()

        switch self {
        case .equals(let field, let value):
            return (
                "#\(field) = :\(field)",
                ["#\(field)": field],
                [":\(field)": try encoder.encodeKey(value)]
            )

        case .beginsWith(let field, let prefix):
            return (
                "begins_with(#\(field), :\(field))",
                ["#\(field)": field],
                [":\(field)": try encoder.encodeKey(prefix)]
            )

        case .contains(let field, let substring):
            return (
                "contains(#\(field), :\(field))",
                ["#\(field)": field],
                [":\(field)": try encoder.encodeKey(substring)]
            )
        }
    }
}
fileprivate extension Dictionary where Key == String, Value == Codable {
    func toExpression() throws -> [String: AttributeValue] {
        let encoder = DynamoDBEncoder()
        var keyDict: [String: DynamoDBClientTypes.AttributeValue] = [:]
        for (key, value) in self {
            let encoded = try encoder.encodeKey(value)
            keyDict[key] = encoded
        }

        return keyDict
    }
}
