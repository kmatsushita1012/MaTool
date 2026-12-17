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
            purchaseWrite = putOperation(
                PurchaseRecordRecord(record), condition: sponsorshipNotificationCondition(oldRecord))
        } else {
            purchaseWrite = putOperation(
                PurchaseRecordRecord(record), condition: .init([.absent(["pk"])]))
        }
        var writes = [purchaseWrite]
        if oldRecord == nil {
            writes.append(
                putOperation(
                    PurchaseSeriesRecord(record), condition: .init([.absent(["sk"])])))
        }
        if bindsTransactionSeries {
            writes.append(
                putOperation(
                    PurchaseSeriesBindingRecord(binding: record), condition: .init([.absent(["sk"])])
                ))
        }
        writes.append(
            putOperation(
                SponsorshipRecord(sponsorship),
                condition: sponsorshipRevisionCondition(replacingSponsorship)
            ))
        if let ownerId = sponsorship.ownerId {
            writes.append(
                putOperation(
                    SponsorshipOwnerRecord(ownerId: ownerId, sponsorship: sponsorship),
                    condition: sponsorshipRevisionCondition(replacingSponsorship)
                ))
            writes.append(
                putOperation(
                    PurchaseHistoryRecord(ownerId: ownerId, item: history),
                    condition: .init([.absent(["pk"])])
                ))
        } else if replacingSponsorship == nil {
            writes.append(
                putOperation(
                    SilverSponsorshipUniqueRecord(
                        editionId: sponsorship.editionId, originalTransactionId: record.originalTransactionId),
                    condition: .init([.absent(["pk"])])
                ))
        }
        writes.append(contentsOf: sponsorshipSourceWrites(for: [sponsorship]))
        do {
            try await store.writeAtomically(writes)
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
            recordWrite = putOperation(
                PurchaseRecordRecord(record), condition: sponsorshipNotificationCondition(oldRecord))
        } else {
            recordWrite = putOperation(
                PurchaseRecordRecord(record), condition: .init([.absent(["pk"])]))
        }
        var writes = [recordWrite]
        writes.append(
            contentsOf:
                expectedPurchaseSources
                .filter { $0.transactionId != record.transactionId }
                .sorted { $0.transactionId < $1.transactionId }
                .map(purchaseSourceConditionCheck))
        if oldRecord == nil {
            writes.append(
                putOperation(
                    PurchaseSeriesRecord(record), condition: .init([.absent(["sk"])])))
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
                putOperation(
                    PurchaseHistoryRecord(ownerId: ownerId, item: history),
                    condition: .init([.absent(["pk"])])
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
                putOperation(
                    SponsorshipRecord(sponsorship),
                    condition: sponsorshipRevisionCondition(expected)
                ))
            if let ownerId = sponsorship.ownerId {
                writes.append(
                    putOperation(
                        SponsorshipOwnerRecord(ownerId: ownerId, sponsorship: sponsorship),
                        condition: sponsorshipRevisionCondition(expected)
                    ))
            }
        }
        writes.append(contentsOf: sponsorshipSourceWrites(for: updatedSponsorships))
        do {
            try await store.writeAtomically(writes)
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
        let purchaseWrite = putOperation(
            PurchaseRecordRecord(record), condition: purchaseCondition(replacing: oldRecord))
        let history = PurchaseHistoryItem(
            transactionId: record.transactionId,
            productId: record.productId,
            creditedAmount: record.creditedAmount,
            purchasedAt: record.purchasedAt
        )
        let historyKey = PurchaseHistoryRecord.keys(
            storeId: storeId, purchasedAt: record.purchasedAt, transactionId: record.transactionId)
        let historyRecord = PurchaseHistoryRecord(pk: historyKey.pk, sk: historyKey.sk, content: history)
        let historyWrite = putOperation(
            historyRecord, condition: .init([.absent(["pk"])]))
        let balanceWrite = balanceUpdate(
            storeId: storeId, expected: credit, newBalance: newBalance, newLastPurchasedAt: newLastPurchasedAt)

        do {
            try await store.writeAtomically([purchaseWrite, historyWrite, balanceWrite])
            return true
        } catch {
            let latestPurchase = try await get(transactionId: record.transactionId)
            let latestCredit = try await credits.get(storeId: storeId)
            if latestPurchase != oldRecord || latestCredit != credit { return false }
            throw error
        }
    }

    func createRefundMarker(_ record: PurchaseRecord) async throws -> Bool {
        let write = putOperation(
            PurchaseRecordRecord(record), condition: .init([.absent(["pk"])]))
        do {
            try await store.writeAtomically([write])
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
        let purchaseWrite = putOperation(
            PurchaseRecordRecord(record), condition: latestRefundEventCondition(oldRecord))
        var writes = [purchaseWrite]
        if let credit, let newBalance, credit.balance != newBalance {
            writes.append(
                balanceUpdate(
                    storeId: credit.storeId, expected: credit, newBalance: newBalance, newLastPurchasedAt: nil))
        }

        do {
            try await store.writeAtomically(writes)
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

    private func purchaseCondition(replacing oldRecord: PurchaseRecord?) -> PurchaseTransactionCondition {
        guard let oldRecord else { return .init([.absent(["pk"])]) }
        var predicates: [PurchaseTransactionCondition.Predicate] = [
            .exists(["pk"]),
            .equals(["content", "creditGranted"], false),
            .equals(["content", "refundStatus"], oldRecord.refundStatus),
            .equals(["content", "refundDeductedCredits"], oldRecord.refundDeductedCredits)
        ]
        appendRefundDateCondition(oldRecord.lastRefundEventSignedDate, to: &predicates)
        return .init(predicates)
    }

    private func balanceUpdate(
        storeId: Store.ID,
        expected: CreditAccount,
        newBalance: Int,
        newLastPurchasedAt: Date? = nil
    ) -> PurchaseTransactionOperation {
        var updatedCredit = expected
        updatedCredit.balance = newBalance
        if let newLastPurchasedAt { updatedCredit.lastPurchasedAt = newLastPurchasedAt }
        let updatedRecord = Record(pk: "STORE#\(storeId)", sk: "CREDIT", content: updatedCredit)
        var predicates: [PurchaseTransactionCondition.Predicate] = [
            .exists(["pk"]),
            .exists(["sk"]),
            .equals(["content", "balance"], expected.balance)
        ]
        if let lastPurchasedAt = expected.lastPurchasedAt {
            predicates.append(.equals(["content", "lastPurchasedAt"], lastPurchasedAt))
        } else {
            predicates.append(.isNull(["content", "lastPurchasedAt"]))
        }
        return .put(record: updatedRecord, condition: .init(predicates))
    }

    private func latestRefundEventCondition(_ oldRecord: PurchaseRecord) -> PurchaseTransactionCondition {
        var predicates: [PurchaseTransactionCondition.Predicate] = [
            .exists(["pk"]),
            .equals(["content", "creditGranted"], oldRecord.creditGranted),
            .equals(["content", "refundStatus"], oldRecord.refundStatus),
            .equals(["content", "refundDeductedCredits"], oldRecord.refundDeductedCredits)
        ]
        appendRefundDateCondition(oldRecord.lastRefundEventSignedDate, to: &predicates)
        return .init(predicates)
    }

    private func sponsorshipNotificationCondition(_ oldRecord: PurchaseRecord) -> PurchaseTransactionCondition {
        var predicates: [PurchaseTransactionCondition.Predicate] = [
            .exists(["pk"]),
            .equals(["content", "refundStatus"], oldRecord.refundStatus),
            .equals(["content", "originalTransactionId"], oldRecord.originalTransactionId)
        ]
        appendOptionalCondition(oldRecord.ownerId, path: ["content", "ownerId"], to: &predicates)
        appendOptionalCondition(oldRecord.festivalId, path: ["content", "festivalId"], to: &predicates)
        appendOptionalCondition(oldRecord.editionId, path: ["content", "editionId"], to: &predicates)
        appendOptionalCondition(oldRecord.plan, path: ["content", "plan"], to: &predicates)
        appendRefundDateCondition(oldRecord.lastRefundEventSignedDate, to: &predicates)
        return .init(predicates)
    }

    private func purchaseSourceConditionCheck(_ expected: PurchaseRecord) -> PurchaseTransactionOperation {
        var predicates: [PurchaseTransactionCondition.Predicate] = [
            .exists(["pk"]),
            .equals(["content", "originalTransactionId"], expected.originalTransactionId),
            .equals(["content", "refundStatus"], expected.refundStatus)
        ]
        appendRefundDateCondition(expected.lastRefundEventSignedDate, to: &predicates)
        return .conditionCheck(
            keys: ["pk": "PURCHASE#\(expected.transactionId)", "sk": "METADATA"],
            condition: .init(predicates)
        )
    }

    private func putOperation<R: RecordProtocol>(
        _ record: R,
        condition: PurchaseTransactionCondition? = nil
    ) -> PurchaseTransactionOperation {
        .put(record: record, condition: condition)
    }

    private func sponsorshipSourceWrites(
        for sponsorships: [Sponsorship]
    ) -> [PurchaseTransactionOperation] {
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
        return references.keys.sorted().compactMap { key in
            guard let reference = references[key] else { return nil }
            return putOperation(reference)
        }
    }

    private func sponsorshipRevisionCondition(_ replacing: Sponsorship?) -> PurchaseTransactionCondition {
        guard let replacing else { return .init([.absent(["pk"])]) }
        return .init([
            .exists(["pk"]),
            .equals(["content", "revision"], replacing.revision)
        ])
    }

    private func appendRefundDateCondition(
        _ date: Date?,
        to predicates: inout [PurchaseTransactionCondition.Predicate]
    ) {
        appendOptionalCondition(date, path: ["content", "lastRefundEventSignedDate"], to: &predicates)
    }

    private func appendOptionalCondition<Value: Codable & Sendable>(
        _ value: Value?,
        path: [String],
        to predicates: inout [PurchaseTransactionCondition.Predicate]
    ) {
        if let value {
            predicates.append(.equals(path, value))
        } else {
            predicates.append(.isNull(path))
        }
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
