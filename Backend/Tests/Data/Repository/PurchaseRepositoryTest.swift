import Dependencies
import Foundation
import Shared
import Testing
@testable import Backend

struct PurchaseRepositoryTest {
    @Test("購入系列は強整合のDataStore queryで取引参照を取得する")
    func seriesUsesStronglyConsistentBaseTableQuery() async throws {
        let purchase = sponsorshipRecord(transactionId: "renewal-2", originalTransactionId: "series-1")
        var wasConsistent = false
        let dataStore = DataStoreMock(
            getHandler: { keys, _ in
                #expect(keys["pk"] as? String == "PURCHASE#renewal-2")
                return try encodeForDataStore(Record(
                    pk: "PURCHASE#renewal-2", sk: "METADATA", content: purchase
                ))
            },
            consistentQueryHandler: { index, conditions, filters, limit, ascending, consistent, _ in
                #expect(index == nil)
                #expect(filters.isEmpty)
                #expect(limit == nil)
                #expect(ascending)
                wasConsistent = consistent
                #expect(conditions.contains { isPurchaseSeriesKey($0, originalTransactionId: "series-1") })
                let reference = Record(
                    pk: "PURCHASESERIES#series-1", sk: "TRANSACTION#renewal-2",
                    type: "PURCHASESERIESREFERENCE",
                    content: PurchaseSeriesFixture(transactionId: "renewal-2")
                )
                return try encodeForDataStore([reference])
            }
        )

        let results = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().series(originalTransactionId: "series-1")
        }

        #expect(wasConsistent)
        #expect(results == [purchase])
    }

    @Test("協賛購入はPurchaseRecord・系列・資格・広告主履歴を同一transactionに保存する")
    func sponsorshipPurchaseWritesQualificationAtomically() async throws {
        let purchase = sponsorshipRecord(transactionId: "gold-transaction", originalTransactionId: "gold-series", ownerId: "owner-1")
        let sponsorship = Sponsorship(
            id: "opaque-sponsorship", editionId: "edition-2026", ownerId: "owner-1",
            name: "Gold sponsor", plan: .gold, grantedAt: purchase.purchasedAt,
            sourceTransactionIds: [purchase.transactionId]
        )
        let history = PurchaseHistoryItem(
            transactionId: purchase.transactionId, productId: purchase.productId,
            purchasedAt: purchase.purchasedAt, plan: .gold,
            festivalId: "festival-1", editionId: "edition-2026"
        )
        let dataStore = DataStoreMock(transactWriteHandler: { _ in })

        let committed = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().saveSponsorshipPurchase(
                purchase, replacing: nil, sponsorship: sponsorship, replacingSponsorship: nil,
                history: history, bindsTransactionSeries: true
            )
        }

        #expect(committed)
        let writes = try #require(dataStore.lastTransaction)
        #expect(writes.count == 7)
        guard case let .put(_, purchaseCondition, _, _) = writes[0],
              case let .put(_, seriesCondition, _, _) = writes[1],
              case let .put(_, bindingCondition, _, _) = writes[2] else {
            Issue.record("購入台帳・取引系列参照・系列BindingのPutが transaction に含まれていません。")
            return
        }
        #expect(purchaseCondition == "attribute_not_exists(#pk)")
        #expect(seriesCondition == "attribute_not_exists(#sk)")
        #expect(bindingCondition == "attribute_not_exists(#sk)")
    }

    @Test("通知先行レコードのClaim更新はFestival・owner・Editionの旧値を条件確認する")
    func sponsorshipClaimConditionProtectsNotificationBinding() async throws {
        let oldRecord = PurchaseRecord(
            transactionId: "silver-transaction", originalTransactionId: "silver-series",
            productId: "sponsorship.silver.annual", plan: .silver,
            purchasedAt: Date(timeIntervalSince1970: 1_700_000_000),
            environment: "Sandbox", lastRefundEventSignedDate: Date(timeIntervalSince1970: 1_700_000_050)
        )
        let newRecord = PurchaseRecord(
            transactionId: oldRecord.transactionId, originalTransactionId: oldRecord.originalTransactionId,
            festivalId: "festival-1", editionId: "edition-2026",
            productId: oldRecord.productId, plan: .silver,
            purchasedAt: oldRecord.purchasedAt, environment: oldRecord.environment,
            lastRefundEventSignedDate: oldRecord.lastRefundEventSignedDate
        )
        let sponsorship = Sponsorship(
            id: "opaque-silver", editionId: "edition-2026", name: "Silver",
            plan: .silver, grantedAt: newRecord.purchasedAt,
            sourceTransactionIds: [newRecord.transactionId]
        )
        let history = PurchaseHistoryItem(
            transactionId: newRecord.transactionId, productId: newRecord.productId,
            purchasedAt: newRecord.purchasedAt, plan: .silver,
            festivalId: "festival-1", editionId: "edition-2026"
        )
        let dataStore = DataStoreMock(transactWriteHandler: { _ in })

        _ = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().saveSponsorshipPurchase(
                newRecord, replacing: oldRecord, sponsorship: sponsorship, replacingSponsorship: nil,
                history: history, bindsTransactionSeries: true
            )
        }

        let writes = try #require(dataStore.lastTransaction)
        guard case let .put(_, condition, _, _) = writes[0] else {
            Issue.record("Claim条件付きの台帳Putがありません。")
            return
        }
        #expect(condition?.contains("attribute_type(#content.#ownerId, :nullType)") == true)
        #expect(condition?.contains("attribute_type(#content.#festivalId, :nullType)") == true)
        #expect(condition?.contains("attribute_type(#content.#editionId, :nullType)") == true)
    }

    @Test("既存協賛の購入更新は読み取ったrevisionに条件を付ける")
    func sponsorshipUpdateUsesRevisionCondition() async throws {
        let oldSponsorship = Sponsorship(
            id: "opaque-gold", editionId: "edition-2026", ownerId: "owner-1",
            name: "Gold", plan: .gold, grantedAt: Date(timeIntervalSince1970: 1_700_000_000),
            sourceTransactionIds: ["gold-previous"], revision: 4
        )
        let updatedSponsorship = Sponsorship(
            id: oldSponsorship.id, editionId: oldSponsorship.editionId, ownerId: oldSponsorship.ownerId,
            name: oldSponsorship.name, plan: oldSponsorship.plan, grantedAt: oldSponsorship.grantedAt,
            sourceTransactionIds: ["gold-previous", "gold-current"], revision: 5
        )
        let purchase = sponsorshipRecord(transactionId: "gold-current", originalTransactionId: "gold-series", ownerId: "owner-1")
        let history = PurchaseHistoryItem(
            transactionId: purchase.transactionId, productId: purchase.productId,
            purchasedAt: purchase.purchasedAt, plan: .gold,
            festivalId: "festival-1", editionId: "edition-2026"
        )
        let dataStore = DataStoreMock(transactWriteHandler: { _ in })

        _ = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().saveSponsorshipPurchase(
                purchase, replacing: nil, sponsorship: updatedSponsorship,
                replacingSponsorship: oldSponsorship, history: history,
                bindsTransactionSeries: false
            )
        }

        let writes = try #require(dataStore.lastTransaction)
        #expect(writes.count == 7)
        for index in [2, 3] {
            guard case let .put(_, condition, _, values) = writes[index] else {
                Issue.record("協賛本体と広告主参照を条件付きで保存していません。")
                return
            }
            #expect(condition == "attribute_exists(#pk) AND #content.#revision = :revision")
            #expect(values[":revision"] == .n("4"))
        }
    }

    @Test("返金台帳と資格更新を一つのtransactionでrevision比較付き保存する")
    func sponsorshipRefundWritesQualificationAtomically() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let oldRecord = PurchaseRecord(
            transactionId: "refund-tx", originalTransactionId: "refund-series",
            ownerId: "owner-1", festivalId: "festival-1", editionId: "edition-2026",
            productId: "sponsorship.gold.single", plan: .gold, purchasedAt: date,
            environment: "Sandbox"
        )
        let updatedRecord = PurchaseRecord(
            transactionId: oldRecord.transactionId, originalTransactionId: oldRecord.originalTransactionId,
            ownerId: oldRecord.ownerId, festivalId: oldRecord.festivalId, editionId: oldRecord.editionId,
            productId: oldRecord.productId, plan: .gold, purchasedAt: oldRecord.purchasedAt,
            environment: oldRecord.environment, refundStatus: .refunded,
            lastRefundEventSignedDate: date.addingTimeInterval(60), refundedAt: date.addingTimeInterval(60)
        )
        let oldSponsorship = Sponsorship(
            id: "opaque-gold", editionId: "edition-2026", ownerId: "owner-1",
            name: "Gold", plan: .gold, grantedAt: date,
            sourceTransactionIds: [oldRecord.transactionId], revision: 2
        )
        let updatedSponsorship = Sponsorship(
            id: oldSponsorship.id, editionId: oldSponsorship.editionId, ownerId: oldSponsorship.ownerId,
            name: oldSponsorship.name, plan: oldSponsorship.plan, grantedAt: oldSponsorship.grantedAt,
            revokedAt: date.addingTimeInterval(60), sourceTransactionIds: oldSponsorship.sourceTransactionIds,
            revision: 3
        )
        let dataStore = DataStoreMock(transactWriteHandler: { _ in })

        let committed = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().saveSponsorshipNotification(
                updatedRecord, replacing: oldRecord, expectedSponsorships: [oldSponsorship],
                sponsorships: [updatedSponsorship]
            )
        }

        #expect(committed)
        let writes = try #require(dataStore.lastTransaction)
        #expect(writes.count == 4)
        for index in [1, 2] {
            guard case let .put(_, condition, _, values) = writes[index] else {
                Issue.record("返金対象の資格を条件付きで保存していません。")
                return
            }
            #expect(condition == "attribute_exists(#pk) AND #content.#revision = :revision")
            #expect(values[":revision"] == .n("2"))
        }
    }

    @Test("購入付与は台帳・店舗履歴・Credit を一つの transaction にまとめる")
    func grantWritesAllRecordsAtomically() async throws {
        let record = makeRecord()
        let credit = CreditAccount(storeId: "store-1", balance: 100)
        let dataStore = DataStoreMock(transactWriteHandler: { _ in })
        let credits = CreditRepositorySpy(account: credit)

        let committed = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0[CreditRepositoryKey.self] = credits
        } operation: {
            try await PurchaseRepository().grant(
                record,
                replacing: nil,
                credit: credit,
                newBalance: 600,
                newLastPurchasedAt: record.purchasedAt
            )
        }

        #expect(committed)
        guard let writes = dataStore.lastTransaction else {
            Issue.record("購入の transaction が記録されていません。")
            return
        }
        #expect(writes.count == 3)
        guard case let .put(_, purchaseCondition, _, _) = writes[0],
              case let .put(_, historyCondition, _, _) = writes[1],
              case .update = writes[2] else {
            Issue.record("購入・履歴・Credit の3操作が transaction に含まれていません。")
            return
        }
        #expect(purchaseCondition == "attribute_not_exists(#pk)")
        #expect(historyCondition == "attribute_not_exists(#pk)")
    }

    @Test("transaction が既存購入と Credit 競合を検出した場合は二重付与しない")
    func grantReturnsFalseWhenTransactionWasAlreadyApplied() async throws {
        let record = makeRecord()
        let credit = CreditAccount(storeId: "store-1", balance: 600, lastPurchasedAt: record.purchasedAt)
        let existingRecord = try JSONEncoder().encode(Record(
            pk: "PURCHASE#\(record.transactionId)",
            sk: "METADATA",
            content: record
        ))
        let dataStore = DataStoreMock(
            getHandler: { _, _ in existingRecord },
            transactWriteHandler: { _ in throw TestError.intentional }
        )
        let credits = CreditRepositorySpy(account: credit)

        let committed = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0[CreditRepositoryKey.self] = credits
        } operation: {
            try await PurchaseRepository().grant(
                record,
                replacing: nil,
                credit: CreditAccount(storeId: "store-1", balance: 100),
                newBalance: 600,
                newLastPurchasedAt: record.purchasedAt
            )
        }

        #expect(!committed)
        #expect(dataStore.lastTransaction?.count == 3)
    }

    @Test("返金状態の更新と Credit 減算は一つの条件付き transaction で確定する")
    func refundNotificationUpdatesPurchaseAndCreditAtomically() async throws {
        var oldRecord = makeRecord()
        oldRecord.lastRefundEventSignedDate = Date(timeIntervalSince1970: 1_700_000_050)
        let refundedAt = Date(timeIntervalSince1970: 1_700_000_100)
        let newRecord = PurchaseRecord(
            transactionId: oldRecord.transactionId,
            storeId: oldRecord.storeId,
            appAccountToken: oldRecord.appAccountToken,
            productId: oldRecord.productId,
            creditedAmount: oldRecord.creditedAmount,
            purchasedAt: oldRecord.purchasedAt,
            environment: oldRecord.environment,
            creditGranted: true,
            refundStatus: .refunded,
            refundDeductedCredits: 100,
            lastRefundEventSignedDate: refundedAt,
            refundedAt: refundedAt
        )
        let credit = CreditAccount(storeId: "store-1", balance: 100)
        let dataStore = DataStoreMock(transactWriteHandler: { _ in })
        let credits = CreditRepositorySpy(account: credit)

        let committed = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0[CreditRepositoryKey.self] = credits
        } operation: {
            try await PurchaseRepository().applyNotification(
                newRecord,
                replacing: oldRecord,
                credit: credit,
                newBalance: 0
            )
        }

        #expect(committed)
        guard let writes = dataStore.lastTransaction,
              writes.count == 2,
              case let .put(_, purchaseCondition, _, _) = writes[0],
              case let .update(_, _, balanceCondition, _, _) = writes[1] else {
            Issue.record("返金状態と Credit 更新が同一 transaction にありません。")
            return
        }
        #expect(purchaseCondition?.contains("#content.#lastRefundDate = :lastRefundDate") == true)
        #expect(balanceCondition?.contains("#content.#balance = :oldBalance") == true)
    }
    @Test("transactionIdから購入台帳を強整合読み取りする")
    func getFetchesPurchaseByExactKey() async throws {
        let record = makeRecord()
        var readKeys: [String: Codable] = [:]
        let dataStore = DataStoreMock(getHandler: { keys, _ in
            readKeys = keys
            return try encodeForDataStore(Record(
                pk: "PURCHASE#transaction-1", sk: "METADATA", content: record
            ))
        })

        let fetched = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().get(transactionId: record.transactionId)
        }

        #expect(fetched == record)
        #expect(readKeys["pk"] as? String == "PURCHASE#transaction-1")
        #expect(readKeys["sk"] as? String == "METADATA")
    }

    @Test("購入履歴は店舗PKに限定し新しい順へ並ぶqueryを指定する")
    func historyUsesStorePartitionAndDescendingQuery() async throws {
        let record = makeRecord()
        let history = PurchaseHistoryItem(
            transactionId: record.transactionId,
            productId: record.productId,
            creditedAmount: record.creditedAmount,
            purchasedAt: record.purchasedAt
        )
        var wasDescending = false
        let dataStore = DataStoreMock(queryHandler: { index, conditions, filters, limit, ascending, _ in
            #expect(index == nil)
            #expect(conditions.count == 2)
            #expect(filters.isEmpty)
            #expect(limit == nil)
            wasDescending = !ascending
            return try encodeForDataStore([
                Record(pk: "STORE#store-1", sk: "PURCHASE#2026#transaction-1", content: history)
            ])
        })

        let entries = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().history(storeId: "store-1")
        }

        #expect(wasDescending)
        #expect(entries.count == 1)
        #expect(entries.first?.transactionId == record.transactionId)
    }

    @Test("返金マーカーの新規登録は購入台帳に条件付き一件Putする")
    func refundMarkerCreateUsesConditionalPut() async throws {
        let marker = makeRecord()
        let dataStore = DataStoreMock(transactWriteHandler: { _ in })

        let inserted = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().createRefundMarker(marker)
        }

        #expect(inserted)
        let writes = try #require(dataStore.lastTransaction)
        #expect(writes.count == 1)
        guard case let .put(_, condition, _, _) = writes[0] else {
            Issue.record("返金マーカーがPutではない")
            return
        }
        #expect(condition == "attribute_not_exists(#pk)")
    }

    @Test("既存マーカーが競合した場合は再作成せずfalseを返す")
    func existingRefundMarkerIsIdempotent() async throws {
        let marker = makeRecord()
        let dataStore = DataStoreMock(
            getHandler: { _, _ in
                try encodeForDataStore(Record(
                    pk: "PURCHASE#transaction-1", sk: "METADATA", content: marker
                ))
            },
            transactWriteHandler: { _ in throw TestError.intentional }
        )

        let inserted = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().createRefundMarker(marker)
        }

        #expect(!inserted)
    }

    @Test("既存の未付与レコードを付与する際は返金日時も楽観ロック条件へ入れる")
    func grantWithPriorRefundDateChecksPriorVersion() async throws {
        var prior = makeRecord()
        prior.creditGranted = false
        prior.lastRefundEventSignedDate = Date(timeIntervalSince1970: 1_700_000_100)
        let credit = CreditAccount(storeId: "store-1", balance: 0)
        let dataStore = DataStoreMock(transactWriteHandler: { _ in })

        let updated = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().grant(
                makeRecord(), replacing: prior, credit: credit,
                newBalance: 500, newLastPurchasedAt: prior.purchasedAt
            )
        }

        #expect(updated)
        let writes = try #require(dataStore.lastTransaction)
        guard case let .put(_, condition, _, values) = writes[0] else {
            Issue.record("購入台帳の更新がPutではない")
            return
        }
        #expect(condition?.contains("#content.#lastRefundDate = :lastRefundDate") == true)
        #expect(values[":lastRefundDate"] != nil)
    }


    @Test("店舗IDのない購入台帳をCreditへ付与することを拒否する")
    func grantRequiresStoreID() async {
        let old = makeRecord()
        let record = PurchaseRecord(
            transactionId: old.transactionId,
            storeId: nil,
            appAccountToken: old.appAccountToken,
            productId: old.productId,
            creditedAmount: old.creditedAmount,
            purchasedAt: old.purchasedAt,
            environment: old.environment
        )
        let dataStore = DataStoreMock()
        await #expect(throws: Error.internalServerError("購入記録に店舗IDがありません。")) {
            try await withDependencies {
                $0.dataStoreFactory = { dataStore }
            } operation: {
                try await PurchaseRepository().grant(
                    record, replacing: nil,
                    credit: CreditAccount(storeId: "store-1", balance: 0),
                    newBalance: 500, newLastPurchasedAt: record.purchasedAt
                )
            }
        }
        #expect(dataStore.lastTransaction == nil)
    }

    @Test("通知処理の競合でより新しい台帳が存在すれば古い更新を諦める")
    func outdatedNotificationCannotOverwriteNewerPurchase() async throws {
        let old = makeRecord()
        var latest = old
        latest.refundStatus = .refunded
        let dataStore = DataStoreMock(
            getHandler: { _, _ in
                try encodeForDataStore(Record(
                    pk: "PURCHASE#transaction-1", sk: "METADATA", content: latest
                ))
            },
            transactWriteHandler: { _ in throw TestError.intentional }
        )

        let applied = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().applyNotification(
                old, replacing: old, credit: nil, newBalance: nil
            )
        }
        #expect(!applied)
        #expect(dataStore.lastTransaction?.count == 1)
    }

    @Test("既存台帳の存在しないマーカー作成失敗は元のDB障害を伝播する")
    func refundMarkerPersistsDatabaseErrors() async {
        let dataStore = DataStoreMock(
            getHandler: { _, _ in nil },
            transactWriteHandler: { _ in throw TestError.intentional }
        )
        await #expect(throws: TestError.intentional) {
            try await withDependencies {
                $0.dataStoreFactory = { dataStore }
            } operation: {
                try await PurchaseRepository().createRefundMarker(makeRecord())
            }
        }
    }

    @Test("Credit変動なしの返金通知は台帳だけを書き換える")
    func notificationWithoutBalanceChangeWritesSingleRecord() async throws {
        let prior = makeRecord()
        var updated = prior
        updated.refundStatus = .refunded
        let dataStore = DataStoreMock(transactWriteHandler: { _ in })

        let applied = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().applyNotification(
                updated, replacing: prior,
                credit: CreditAccount(storeId: "store-1", balance: 10),
                newBalance: 10
            )
        }

        #expect(applied)
        let writes = try #require(dataStore.lastTransaction)
        #expect(writes.count == 1)
        guard case let .put(_, condition, _, _) = writes[0] else {
            Issue.record("返金通知の更新がPutではない")
            return
        }
        #expect(condition?.contains("attribute_type(#content.#lastRefundDate") == true)
    }


}

private func makeRecord() -> PurchaseRecord {
    PurchaseRecord(
        transactionId: "transaction-1",
        storeId: "store-1",
        appAccountToken: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        productId: "credit-500",
        creditedAmount: 500,
        purchasedAt: Date(timeIntervalSince1970: 1_700_000_000),
        environment: "Sandbox",
        creditGranted: true
    )
}

private func sponsorshipRecord(
    transactionId: String,
    originalTransactionId: String,
    ownerId: String? = nil
) -> PurchaseRecord {
    PurchaseRecord(
        transactionId: transactionId,
        originalTransactionId: originalTransactionId,
        ownerId: ownerId,
        festivalId: "festival-1",
        editionId: "edition-2026",
        productId: ownerId == nil ? "sponsorship.silver.single" : "sponsorship.gold.single",
        plan: ownerId == nil ? .silver : .gold,
        purchasedAt: Date(timeIntervalSince1970: 1_700_000_000),
        environment: "Sandbox"
    )
}

private func isPurchaseSeriesKey(_ condition: QueryCondition, originalTransactionId: String) -> Bool {
    switch condition {
    case let .equals(field, value):
        guard let value = value as? String else { return false }
        return field == "pk" && value == "PURCHASESERIES#\(originalTransactionId)"
    case let .beginsWith(field, prefix):
        return field == "sk" && prefix == "TRANSACTION#"
    case .between(_, _, _):
        return false
    }
}

private struct PurchaseSeriesFixture: Entity, Identifiable {
    let transactionId: String
    var id: String { transactionId }
}
