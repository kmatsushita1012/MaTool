import Dependencies
import Foundation
import Shared

enum PurchaseRepositoryKey: DependencyKey {
    static let liveValue: any PurchaseRepositoryProtocol = PurchaseRepository()
}

extension DependencyValues {
    var purchaseRepository: any PurchaseRepositoryProtocol {
        get { self[PurchaseRepositoryKey.self] }
        set { self[PurchaseRepositoryKey.self] = newValue }
    }
}

protocol PurchaseRepositoryProtocol: Sendable {
    func get(transactionId: String) async throws -> PurchaseRecord?
    func series(originalTransactionId: String) async throws -> [PurchaseRecord]
    func history(storeId: Store.ID) async throws -> [PurchaseHistoryItem]
    func advertiserHistory(ownerId: String) async throws -> [PurchaseHistoryItem]
    func saveSponsorshipPurchase(
        _ record: PurchaseRecord, replacing oldRecord: PurchaseRecord?, sponsorship: Sponsorship,
        replacingSponsorship: Sponsorship?, history: PurchaseHistoryItem, bindsTransactionSeries: Bool
    ) async throws -> Bool
    func saveSponsorshipNotification(
        _ record: PurchaseRecord, replacing oldRecord: PurchaseRecord?, expectedPurchaseSources: [PurchaseRecord],
        expectedSponsorships: [Sponsorship], sponsorships: [Sponsorship]
    ) async throws -> Bool
    func grant(
        _ record: PurchaseRecord, replacing oldRecord: PurchaseRecord?, credit: CreditAccount, newBalance: Int,
        newLastPurchasedAt: Date
    ) async throws -> Bool
    func createRefundMarker(_ record: PurchaseRecord) async throws -> Bool
    func applyNotification(
        _ record: PurchaseRecord, replacing oldRecord: PurchaseRecord, credit: CreditAccount?, newBalance: Int?
    ) async throws -> Bool
}

struct PurchaseRepository: PurchaseRepositoryProtocol {
    private let store: any LimitedMonetaryPurchaseTransactionDataStore
    private let encoder = DynamoDBEncoder()
    @Dependency(CreditRepositoryKey.self) private var credits

    init() {
        @Dependency(\.limitedMonetaryPurchaseTransactionDataStoreFactory) var storeFactory
        store = storeFactory()
    }

    func get(transactionId: String) async throws -> PurchaseRecord? {
        try await store.get(
            pk: "PURCHASE#\(transactionId)", sk: "METADATA", consistentRead: true, as: PurchaseRecordRecord.self)?
            .content
    }

    func series(originalTransactionId: String) async throws -> [PurchaseRecord] {
        let references = try await store.query(
            indexName: nil,
            keyConditions: [
                .equals("pk", "PURCHASESERIES#\(originalTransactionId)"),
                .beginsWith("sk", "TRANSACTION#")
            ],
            filterConditions: [],
            limit: nil,
            ascending: true,
            consistentRead: true,
            as: PurchaseSeriesRecord.self
        )
        var results: [PurchaseRecord] = []
        for reference in references {
            if let record = try await get(transactionId: reference.content.transactionId) { results.append(record) }
        }
        return results
    }

    func history(storeId: Store.ID) async throws -> [PurchaseHistoryItem] {
        try await store.query(
            indexName: nil,
            keyConditions: [.equals("pk", "STORE#\(storeId)"), .beginsWith("sk", "PURCHASE#")],
            filterConditions: [],
            limit: nil,
            ascending: false,
            consistentRead: true,
            as: PurchaseHistoryRecord.self
        ).map(\.content)
    }

    func advertiserHistory(ownerId: String) async throws -> [PurchaseHistoryItem] {
        try await store.query(
            indexName: nil,
            keyConditions: [.equals("pk", "USER#\(ownerId)"), .beginsWith("sk", "PURCHASE#")],
            filterConditions: [],
            limit: nil,
            ascending: false,
            consistentRead: true,
            as: PurchaseHistoryRecord.self
        ).map(\.content)
    }

    func saveSponsorshipPurchase(
        _ record: PurchaseRecord,
        replacing oldRecord: PurchaseRecord?,
        sponsorship: Sponsorship,
        replacingSponsorship: Sponsorship?,
        history: PurchaseHistoryItem,
        bindsTransactionSeries: Bool
    ) async throws -> Bool {
        // Apple transaction, series references, qualification, source references, and
        // advertiser history commit together so refunds can find every rooted edition.
        let purchaseWrite: PurchaseTransactionOperation
        if let oldRecord {
            let condition = try sponsorshipNotificationCondition(oldRecord)
            purchaseWrite = try putOperation(
                PurchaseRecordRecord(record), condition: condition.expression, names: condition.names,
                values: condition.values)
        } else {
            purchaseWrite = try putOperation(
                PurchaseRecordRecord(record), condition: "attribute_not_exists(#pk)", names: ["#pk": "pk"], values: [:])
        }
        var writes = [purchaseWrite]
        if oldRecord == nil {
            writes.append(
                try putOperation(
                    PurchaseSeriesRecord(record), condition: "attribute_not_exists(#sk)", names: ["#sk": "sk"],
                    values: [:]))
        }
        if bindsTransactionSeries {
            writes.append(
                try putOperation(
                    PurchaseSeriesBindingRecord(binding: record), condition: "attribute_not_exists(#sk)",
                    names: ["#sk": "sk"], values: [:]
                ))
        }
        writes.append(
            try putOperation(
                SponsorshipRecord(sponsorship),
                condition: sponsorshipRevisionCondition(replacingSponsorship),
                names: sponsorshipRevisionNames(replacingSponsorship),
                values: try sponsorshipRevisionValues(replacingSponsorship)
            ))
        if let ownerId = sponsorship.ownerId {
            writes.append(
                try putOperation(
                    SponsorshipOwnerRecord(ownerId: ownerId, sponsorship: sponsorship),
                    condition: sponsorshipRevisionCondition(replacingSponsorship),
                    names: sponsorshipRevisionNames(replacingSponsorship),
                    values: try sponsorshipRevisionValues(replacingSponsorship)
                ))
            writes.append(
                try putOperation(
                    PurchaseHistoryRecord(ownerId: ownerId, item: history),
                    condition: "attribute_not_exists(#pk)", names: ["#pk": "pk"], values: [:]
                ))
        } else if replacingSponsorship == nil {
            writes.append(
                try putOperation(
                    SilverSponsorshipUniqueRecord(
                        editionId: sponsorship.editionId, originalTransactionId: record.originalTransactionId),
                    condition: "attribute_not_exists(#pk)", names: ["#pk": "pk"], values: [:]
                ))
        }
        writes.append(contentsOf: try sponsorshipSourceWrites(for: [sponsorship]))
        do {
            try await store.transactWrite(writes)
            return true
        } catch {
            if try await get(transactionId: record.transactionId) != oldRecord { return false }
            if let replacingSponsorship {
                let latest = try await store.get(
                    pk: "EDITION#\(replacingSponsorship.editionId)",
                    sk: "SPONSORSHIP#\(replacingSponsorship.id)",
                    consistentRead: true,
                    as: SponsorshipRecord.self
                )?.content
                if latest?.revision != replacingSponsorship.revision { return false }
            } else {
                if let ownerId = sponsorship.ownerId,
                    try await store.get(
                        pk: "USER#\(ownerId)", sk: "SPONSORSHIP#\(sponsorship.editionId)",
                        consistentRead: true, as: SponsorshipOwnerRecord.self
                    ) != nil
                {
                    return false
                }
                if sponsorship.ownerId == nil,
                    try await store.get(
                        pk: "EDITION#\(sponsorship.editionId)",
                        sk: "SILVER_SPONSORSHIP#\(record.originalTransactionId)",
                        consistentRead: true, as: SilverSponsorshipUniqueRecord.self
                    ) != nil
                {
                    return false
                }
                if bindsTransactionSeries,
                    try await store.get(
                        pk: "PURCHASESERIES#\(record.originalTransactionId)", sk: "BINDING",
                        consistentRead: true, as: PurchaseSeriesRecord.self
                    ) != nil
                {
                    return false
                }
            }
            throw error
        }
    }

    func saveSponsorshipNotification(
        _ record: PurchaseRecord,
        replacing oldRecord: PurchaseRecord?,
        expectedPurchaseSources: [PurchaseRecord],
        expectedSponsorships: [Sponsorship],
        sponsorships updatedSponsorships: [Sponsorship]
    ) async throws -> Bool {
        // A refund notification must update its purchase source and all affected
        // qualifications together; otherwise a retry could restore a refunded ad.
        let recordWrite: PurchaseTransactionOperation
        if let oldRecord {
            let condition = try sponsorshipNotificationCondition(oldRecord)
            recordWrite = try putOperation(
                PurchaseRecordRecord(record), condition: condition.expression, names: condition.names,
                values: condition.values)
        } else {
            recordWrite = try putOperation(
                PurchaseRecordRecord(record), condition: "attribute_not_exists(#pk)", names: ["#pk": "pk"], values: [:])
        }
        var writes = [recordWrite]
        writes.append(
            contentsOf:
                try expectedPurchaseSources
                .filter { $0.transactionId != record.transactionId }
                .sorted { $0.transactionId < $1.transactionId }
                .map(purchaseSourceConditionCheck))
        if oldRecord == nil {
            writes.append(
                try putOperation(
                    PurchaseSeriesRecord(record), condition: "attribute_not_exists(#sk)", names: ["#sk": "sk"],
                    values: [:]))
        }
        if oldRecord?.festivalId == nil,
            let ownerId = record.ownerId,
            let festivalId = record.festivalId,
            let editionId = record.editionId,
            let plan = record.plan
        {
            let history = PurchaseHistoryItem(
                transactionId: record.transactionId,
                productId: record.productId,
                purchasedAt: record.purchasedAt,
                plan: plan,
                festivalId: festivalId,
                editionId: editionId
            )
            writes.append(
                try putOperation(
                    PurchaseHistoryRecord(ownerId: ownerId, item: history),
                    condition: "attribute_not_exists(#pk)", names: ["#pk": "pk"], values: [:]
                ))
        }
        guard expectedSponsorships.count == updatedSponsorships.count else {
            throw Error.internalServerError("協賛資格の更新対象が一致しません。")
        }
        let expectedByKey = Dictionary(
            uniqueKeysWithValues: expectedSponsorships.map {
                ("\($0.editionId)#\($0.id)", $0)
            })
        for sponsorship in updatedSponsorships {
            guard let expected = expectedByKey["\(sponsorship.editionId)#\(sponsorship.id)"] else {
                throw Error.internalServerError("協賛資格の更新元が見つかりません。")
            }
            writes.append(
                try putOperation(
                    SponsorshipRecord(sponsorship),
                    condition: sponsorshipRevisionCondition(expected),
                    names: sponsorshipRevisionNames(expected),
                    values: try sponsorshipRevisionValues(expected)
                ))
            if let ownerId = sponsorship.ownerId {
                writes.append(
                    try putOperation(
                        SponsorshipOwnerRecord(ownerId: ownerId, sponsorship: sponsorship),
                        condition: sponsorshipRevisionCondition(expected),
                        names: sponsorshipRevisionNames(expected),
                        values: try sponsorshipRevisionValues(expected)
                    ))
            }
        }
        writes.append(contentsOf: try sponsorshipSourceWrites(for: updatedSponsorships))
        do {
            try await store.transactWrite(writes)
            return true
        } catch {
            if try await get(transactionId: record.transactionId) != oldRecord { return false }
            for expected in expectedSponsorships {
                let latest = try await store.get(
                    pk: "EDITION#\(expected.editionId)",
                    sk: "SPONSORSHIP#\(expected.id)",
                    consistentRead: true,
                    as: SponsorshipRecord.self
                )?.content
                if latest?.revision != expected.revision { return false }
            }
            for expected in expectedPurchaseSources where expected.transactionId != record.transactionId {
                if try await get(transactionId: expected.transactionId) != expected { return false }
            }
            throw error
        }
    }

    func grant(
        _ record: PurchaseRecord,
        replacing oldRecord: PurchaseRecord?,
        credit: CreditAccount,
        newBalance: Int,
        newLastPurchasedAt: Date
    ) async throws -> Bool {
        guard let storeId = record.storeId else { throw Error.internalServerError("購入記録に店舗IDがありません。") }
        let condition = try purchaseCondition(replacing: oldRecord)
        let purchaseWrite = try putOperation(
            PurchaseRecordRecord(record), condition: condition.expression, names: condition.names,
            values: condition.values)
        let history = PurchaseHistoryItem(
            transactionId: record.transactionId,
            productId: record.productId,
            creditedAmount: record.creditedAmount,
            purchasedAt: record.purchasedAt
        )
        let historyKey = PurchaseHistoryRecord.keys(
            storeId: storeId, purchasedAt: record.purchasedAt, transactionId: record.transactionId)
        let historyRecord = PurchaseHistoryRecord(pk: historyKey.pk, sk: historyKey.sk, content: history)
        let historyWrite = try putOperation(
            historyRecord, condition: "attribute_not_exists(#pk)", names: ["#pk": "pk"], values: [:])
        let balanceWrite = try balanceUpdate(
            storeId: storeId, expected: credit, newBalance: newBalance, newLastPurchasedAt: newLastPurchasedAt)

        do {
            try await store.transactWrite([purchaseWrite, historyWrite, balanceWrite])
            return true
        } catch {
            let latestPurchase = try await get(transactionId: record.transactionId)
            let latestCredit = try await credits.get(storeId: storeId)
            if latestPurchase != oldRecord || latestCredit != credit { return false }
            throw error
        }
    }

    func createRefundMarker(_ record: PurchaseRecord) async throws -> Bool {
        let write = try putOperation(
            PurchaseRecordRecord(record), condition: "attribute_not_exists(#pk)", names: ["#pk": "pk"], values: [:])
        do {
            try await store.transactWrite([write])
            return true
        } catch {
            if try await get(transactionId: record.transactionId) != nil { return false }
            throw error
        }
    }

    func applyNotification(
        _ record: PurchaseRecord,
        replacing oldRecord: PurchaseRecord,
        credit: CreditAccount?,
        newBalance: Int?
    ) async throws -> Bool {
        let condition = try latestRefundEventCondition(oldRecord)
        let purchaseWrite = try putOperation(
            PurchaseRecordRecord(record), condition: condition.expression, names: condition.names,
            values: condition.values)
        var writes = [purchaseWrite]
        if let credit, let newBalance, credit.balance != newBalance {
            writes.append(
                try balanceUpdate(
                    storeId: credit.storeId, expected: credit, newBalance: newBalance, newLastPurchasedAt: nil))
        }

        do {
            try await store.transactWrite(writes)
            return true
        } catch {
            let latestPurchase = try await get(transactionId: record.transactionId)
            if latestPurchase != oldRecord { return false }
            if let credit, let latestCredit = try await credits.get(storeId: credit.storeId), latestCredit != credit {
                return false
            }
            throw error
        }
    }

    private func purchaseCondition(replacing oldRecord: PurchaseRecord?) throws -> (
        expression: String, names: [String: String], values: [String: DynamoDBAttribute]
    ) {
        guard let oldRecord else {
            return ("attribute_not_exists(#pk)", ["#pk": "pk"], [:])
        }
        let names = [
            "#pk": "pk", "#content": "content", "#creditGranted": "credit_granted", "#refundStatus": "refund_status",
            "#refundDeducted": "refund_deducted_credits", "#lastRefundDate": "last_refund_event_signed_date"
        ]
        var values: [String: DynamoDBAttribute] = [
            ":creditGranted": try encoder.encodeValue(false),
            ":refundStatus": try encoder.encodeValue(oldRecord.refundStatus),
            ":refundDeducted": try encoder.encodeValue(oldRecord.refundDeductedCredits),
            ":nullType": try encoder.encodeValue("NULL")
        ]
        var condition =
            "attribute_exists(#pk) AND #content.#creditGranted = :creditGranted AND #content.#refundStatus = :refundStatus AND #content.#refundDeducted = :refundDeducted"
        if let lastDate = oldRecord.lastRefundEventSignedDate {
            values[":lastRefundDate"] = try encoder.encodeValue(lastDate)
            condition += " AND #content.#lastRefundDate = :lastRefundDate"
        } else {
            condition += " AND attribute_type(#content.#lastRefundDate, :nullType)"
        }
        return (condition, names, values)
    }

    private func balanceUpdate(
        storeId: Store.ID,
        expected: CreditAccount,
        newBalance: Int,
        newLastPurchasedAt: Date? = nil
    ) throws -> PurchaseTransactionOperation {
        let key = ["pk": try encoder.encodeKey("STORE#\(storeId)"), "sk": try encoder.encodeKey("CREDIT")]
        let names = [
            "#pk": "pk", "#sk": "sk", "#content": "content", "#balance": "balance",
            "#lastPurchasedAt": "last_purchased_at"
        ]
        var values: [String: DynamoDBAttribute] = [
            ":oldBalance": try encoder.encodeValue(expected.balance),
            ":newBalance": try encoder.encodeValue(newBalance)
        ]
        var condition = "attribute_exists(#pk) AND attribute_exists(#sk) AND #content.#balance = :oldBalance"
        if let oldDate = expected.lastPurchasedAt {
            values[":oldLastPurchasedAt"] = try encoder.encodeValue(oldDate)
            condition += " AND #content.#lastPurchasedAt = :oldLastPurchasedAt"
        } else {
            values[":nullType"] = try encoder.encodeValue("NULL")
            condition += " AND attribute_type(#content.#lastPurchasedAt, :nullType)"
        }
        var updateExpression = "SET #content.#balance = :newBalance"
        if let newLastPurchasedAt {
            values[":newLastPurchasedAt"] = try encoder.encodeValue(newLastPurchasedAt)
            updateExpression += ", #content.#lastPurchasedAt = :newLastPurchasedAt"
        }
        return .update(
            keys: key,
            updateExpression: updateExpression,
            conditionExpression: condition,
            expressionAttributeNames: names,
            expressionAttributeValues: values
        )
    }

    private func latestRefundEventCondition(_ oldRecord: PurchaseRecord) throws -> (
        expression: String, names: [String: String], values: [String: DynamoDBAttribute]
    ) {
        let names = [
            "#pk": "pk", "#content": "content", "#lastRefundDate": "last_refund_event_signed_date",
            "#creditGranted": "credit_granted", "#refundStatus": "refund_status",
            "#refundDeducted": "refund_deducted_credits"
        ]
        var values: [String: DynamoDBAttribute] = [":nullType": try encoder.encodeValue("NULL")]
        values[":creditGranted"] = try encoder.encodeValue(oldRecord.creditGranted)
        values[":refundStatus"] = try encoder.encodeValue(oldRecord.refundStatus)
        values[":refundDeducted"] = try encoder.encodeValue(oldRecord.refundDeductedCredits)
        var condition =
            "attribute_exists(#pk) AND #content.#creditGranted = :creditGranted AND #content.#refundStatus = :refundStatus AND #content.#refundDeducted = :refundDeducted"
        if let lastDate = oldRecord.lastRefundEventSignedDate {
            values[":lastRefundDate"] = try encoder.encodeValue(lastDate)
            condition += " AND #content.#lastRefundDate = :lastRefundDate"
        } else {
            condition += " AND attribute_type(#content.#lastRefundDate, :nullType)"
        }
        return (condition, names, values)
    }

    private func sponsorshipNotificationCondition(_ oldRecord: PurchaseRecord) throws -> (
        expression: String, names: [String: String], values: [String: DynamoDBAttribute]
    ) {
        var names = [
            "#pk": "pk", "#content": "content", "#refundStatus": "refund_status",
            "#lastRefundDate": "last_refund_event_signed_date"
        ]
        var values: [String: DynamoDBAttribute] = [
            ":refundStatus": try encoder.encodeValue(oldRecord.refundStatus),
            ":nullType": try encoder.encodeValue("NULL")
        ]
        var expression = "attribute_exists(#pk) AND #content.#refundStatus = :refundStatus"
        names["#originalTransactionId"] = "original_transaction_id"
        values[":originalTransactionId"] = try encoder.encodeValue(oldRecord.originalTransactionId)
        expression += " AND #content.#originalTransactionId = :originalTransactionId"

        func appendNullableCondition<Value: Encodable>(
            _ alias: String,
            attribute: String,
            parameter: String,
            value: Value?
        ) throws {
            names[alias] = attribute
            if let value {
                values[parameter] = try encoder.encodeValue(value)
                expression += " AND #content.\(alias) = \(parameter)"
            } else {
                expression += " AND attribute_type(#content.\(alias), :nullType)"
            }
        }
        try appendNullableCondition("#ownerId", attribute: "owner_id", parameter: ":ownerId", value: oldRecord.ownerId)
        try appendNullableCondition(
            "#festivalId", attribute: "festival_id", parameter: ":festivalId", value: oldRecord.festivalId)
        try appendNullableCondition(
            "#editionId", attribute: "edition_id", parameter: ":editionId", value: oldRecord.editionId)
        try appendNullableCondition("#plan", attribute: "plan", parameter: ":plan", value: oldRecord.plan)
        if let eventDate = oldRecord.lastRefundEventSignedDate {
            values[":lastRefundDate"] = try encoder.encodeValue(eventDate)
            expression += " AND #content.#lastRefundDate = :lastRefundDate"
        } else {
            expression += " AND attribute_type(#content.#lastRefundDate, :nullType)"
        }
        return (expression, names, values)
    }

    private func purchaseSourceConditionCheck(_ expected: PurchaseRecord) throws -> PurchaseTransactionOperation {
        let names = [
            "#pk": "pk",
            "#content": "content",
            "#originalTransactionId": "original_transaction_id",
            "#refundStatus": "refund_status",
            "#lastRefundDate": "last_refund_event_signed_date"
        ]
        var values: [String: DynamoDBAttribute] = [
            ":originalTransactionId": try encoder.encodeValue(expected.originalTransactionId),
            ":refundStatus": try encoder.encodeValue(expected.refundStatus)
        ]
        var condition =
            "attribute_exists(#pk) AND #content.#originalTransactionId = :originalTransactionId AND #content.#refundStatus = :refundStatus"
        if let signedDate = expected.lastRefundEventSignedDate {
            values[":lastRefundDate"] = try encoder.encodeValue(signedDate)
            condition += " AND #content.#lastRefundDate = :lastRefundDate"
        } else {
            values[":nullType"] = try encoder.encodeValue("NULL")
            condition += " AND attribute_type(#content.#lastRefundDate, :nullType)"
        }
        return .conditionCheck(
            keys: ["pk": .s("PURCHASE#\(expected.transactionId)"), "sk": .s("METADATA")],
            conditionExpression: condition,
            expressionAttributeNames: names,
            expressionAttributeValues: values
        )
    }

    private func putOperation<R: RecordProtocol>(
        _ record: R,
        condition: String?,
        names: [String: String],
        values: [String: DynamoDBAttribute]
    ) throws -> PurchaseTransactionOperation {
        .put(
            item: try encoder.encode(record),
            conditionExpression: condition,
            expressionAttributeNames: names,
            expressionAttributeValues: values
        )
    }

    private func sponsorshipSourceWrites(
        for sponsorships: [Sponsorship]
    ) throws -> [PurchaseTransactionOperation] {
        var references: [String: SponsorshipSourceRecord] = [:]
        for sponsorship in sponsorships {
            for transactionId in sponsorship.sourceTransactionIds {
                let reference = SponsorshipSourceRecord(
                    transactionId: transactionId,
                    sponsorship: sponsorship
                )
                references["\(reference.pk)#\(reference.sk)"] = reference
            }
        }
        return try references.keys.sorted().map { key in
            guard let reference = references[key] else {
                throw Error.internalServerError("協賛の取引参照を作成できません。")
            }
            return try putOperation(reference, condition: nil, names: [:], values: [:])
        }
    }

    private func sponsorshipRevisionNames(_ replacing: Sponsorship?) -> [String: String] {
        guard replacing != nil else { return ["#pk": "pk"] }
        return ["#pk": "pk", "#content": "content", "#revision": "revision"]
    }

    private func sponsorshipRevisionCondition(_ replacing: Sponsorship?) -> String {
        guard replacing != nil else { return "attribute_not_exists(#pk)" }
        return "attribute_exists(#pk) AND #content.#revision = :revision"
    }

    private func sponsorshipRevisionValues(_ replacing: Sponsorship?) throws -> [String: DynamoDBAttribute] {
        guard let replacing else { return [:] }
        return [":revision": try encoder.encodeValue(replacing.revision)]
    }
}

private typealias PurchaseRecordRecord = Record<PurchaseRecord>
private typealias PurchaseHistoryRecord = Record<PurchaseHistoryItem>
private typealias SponsorshipRecord = Record<Sponsorship>
private typealias PurchaseSeriesRecord = Record<PurchaseSeriesReference>

private struct PurchaseSeriesReference: Entity, Identifiable {
    let transactionId: String
    var id: String { transactionId }
}

private struct SponsorshipOwnerRecord: RecordProtocol {
    typealias Content = Sponsorship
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

private struct SilverSponsorshipUniqueRecord: RecordProtocol {
    typealias Content = PurchaseSeriesReference
    let pk: String
    let sk: String
    let type: String
    let id: String
    let content: PurchaseSeriesReference

    init(editionId: Edition.ID, originalTransactionId: String) {
        pk = "EDITION#\(editionId)"
        sk = "SILVER_SPONSORSHIP#\(originalTransactionId)"
        type = "SILVERSPONSORSHIPREFERENCE"
        id = originalTransactionId
        content = PurchaseSeriesReference(transactionId: originalTransactionId)
    }
}

private extension Record where Content == PurchaseRecord {
    init(_ content: PurchaseRecord) {
        self.init(pk: "PURCHASE#\(content.transactionId)", sk: "METADATA", content: content)
    }
}

private extension Record where Content == PurchaseHistoryItem {
    init(ownerId: String, item: PurchaseHistoryItem) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        self.init(
            pk: "USER#\(ownerId)", sk: "PURCHASE#\(formatter.string(from: item.purchasedAt))#\(item.transactionId)",
            content: item)
    }

    static func keys(storeId: Store.ID, purchasedAt: Date, transactionId: String) -> (pk: String, sk: String) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return ("STORE#\(storeId)", "PURCHASE#\(formatter.string(from: purchasedAt))#\(transactionId)")
    }
}

private extension Record where Content == Sponsorship {
    init(_ sponsorship: Sponsorship) {
        self.init(pk: "EDITION#\(sponsorship.editionId)", sk: "SPONSORSHIP#\(sponsorship.id)", content: sponsorship)
    }
}

private extension Record where Content == PurchaseSeriesReference {
    init(_ purchase: PurchaseRecord) {
        self.init(
            pk: "PURCHASESERIES#\(purchase.originalTransactionId)",
            sk: "TRANSACTION#\(purchase.transactionId)",
            type: "PURCHASESERIESREFERENCE",
            content: PurchaseSeriesReference(transactionId: purchase.transactionId)
        )
    }

    init(binding record: PurchaseRecord) {
        // This conditional pointer serializes the first claim for one original
        // transaction ID; the referenced PurchaseRecord remains authoritative.
        self.init(
            pk: "PURCHASESERIES#\(record.originalTransactionId)",
            sk: "BINDING",
            type: "PURCHASESERIESBINDINGREFERENCE",
            content: PurchaseSeriesReference(transactionId: record.transactionId)
        )
    }
}

private typealias PurchaseSeriesBindingRecord = Record<PurchaseSeriesReference>
