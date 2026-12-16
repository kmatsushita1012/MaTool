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
                return try encodeForDataStore(
                    Record(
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
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().series(originalTransactionId: "series-1")
        }

        #expect(wasConsistent)
        #expect(results == [purchase])
    }

    @Test("購入系列の参照先が削除済みなら存在する台帳だけを返す")
    func seriesSkipsMissingPurchaseRecords() async throws {
        let purchase = sponsorshipRecord(transactionId: "existing-tx", originalTransactionId: "series-with-gap")
        let store = DataStoreMock(
            getHandler: { keys, _ in
                guard keys["pk"] as? String == "PURCHASE#existing-tx" else { return nil }
                return try encodeForDataStore(Record(pk: "PURCHASE#existing-tx", sk: "METADATA", content: purchase))
            },
            consistentQueryHandler: { _, _, _, _, _, _, _ in
                try encodeForDataStore([
                    Record(
                        pk: "PURCHASESERIES#series-with-gap", sk: "TRANSACTION#existing-tx",
                        content: PurchaseSeriesFixture(transactionId: "existing-tx")),
                    Record(
                        pk: "PURCHASESERIES#series-with-gap", sk: "TRANSACTION#deleted-tx",
                        content: PurchaseSeriesFixture(transactionId: "deleted-tx"))
                ])
            }
        )

        let results = try await withDependencies {
            $0.dataStoreFactory = { store }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { store }
        } operation: {
            try await PurchaseRepository().series(originalTransactionId: "series-with-gap")
        }

        #expect(results == [purchase])
        #expect(store.getCallCount == 2)
    }

    @Test("広告主購入履歴はUSER partitionを強整合で新しい順にqueryする")
    func advertiserHistoryUsesUserPartition() async throws {
        let item = PurchaseHistoryItem(
            transactionId: "owner-tx", productId: "sponsorship.gold.single",
            purchasedAt: Date(timeIntervalSince1970: 1_700_000_000), plan: .gold,
            festivalId: "festival-1", editionId: "edition-2026"
        )
        var queryWasCorrect = false
        let store = DataStoreMock(consistentQueryHandler: { index, keys, filters, limit, ascending, consistent, _ in
            queryWasCorrect =
                index == nil && filters.isEmpty && limit == nil && !ascending && consistent
                && keys.contains { isOwnerPurchaseKey($0, ownerId: "owner-1") }
                && keys.contains { isPurchaseHistoryPrefix($0) }
            return try encodeForDataStore([Record(pk: "USER#owner-1", sk: "PURCHASE#2026#owner-tx", content: item)])
        })

        let history = try await withDependencies {
            $0.dataStoreFactory = { store }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { store }
        } operation: {
            try await PurchaseRepository().advertiserHistory(ownerId: "owner-1")
        }

        #expect(queryWasCorrect)
        #expect(history == [item])
    }

    @Test("協賛購入はPurchaseRecord・系列・資格・広告主履歴を同一transactionに保存する")
    func sponsorshipPurchaseWritesQualificationAtomically() async throws {
        let purchase = sponsorshipRecord(
            transactionId: "gold-transaction", originalTransactionId: "gold-series", ownerId: "owner-1")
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
        let dataStore = DataStoreMock(writeAtomicallyHandler: { _ in })

        let committed = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().saveSponsorshipPurchase(
                purchase, replacing: nil, sponsorship: sponsorship, replacingSponsorship: nil,
                history: history, bindsTransactionSeries: true
            )
        }

        #expect(committed)
        let writes = try #require(dataStore.lastAtomicWrite)
        #expect(writes.count == 7)
        guard let purchaseCondition = condition(of: writes[0]),
            let seriesCondition = condition(of: writes[1]),
            let bindingCondition = condition(of: writes[2])
        else {
            Issue.record("購入台帳・取引系列参照・系列BindingのPutが transaction に含まれていません。")
            return
        }
        #expect(hasAbsent(purchaseCondition, ["pk"]))
        #expect(hasAbsent(seriesCondition, ["sk"]))
        #expect(hasAbsent(bindingCondition, ["sk"]))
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
        let dataStore = DataStoreMock(writeAtomicallyHandler: { _ in })

        _ = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().saveSponsorshipPurchase(
                newRecord, replacing: oldRecord, sponsorship: sponsorship, replacingSponsorship: nil,
                history: history, bindsTransactionSeries: true
            )
        }

        let writes = try #require(dataStore.lastAtomicWrite)
        guard let condition = condition(of: writes[0]) else {
            Issue.record("Claim条件付きの台帳Putがありません。")
            return
        }
        #expect(hasNull(condition, ["content", "ownerId"]))
        #expect(hasNull(condition, ["content", "festivalId"]))
        #expect(hasNull(condition, ["content", "editionId"]))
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
        let purchase = sponsorshipRecord(
            transactionId: "gold-current", originalTransactionId: "gold-series", ownerId: "owner-1")
        let history = PurchaseHistoryItem(
            transactionId: purchase.transactionId, productId: purchase.productId,
            purchasedAt: purchase.purchasedAt, plan: .gold,
            festivalId: "festival-1", editionId: "edition-2026"
        )
        let dataStore = DataStoreMock(writeAtomicallyHandler: { _ in })

        _ = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().saveSponsorshipPurchase(
                purchase, replacing: nil, sponsorship: updatedSponsorship,
                replacingSponsorship: oldSponsorship, history: history,
                bindsTransactionSeries: false
            )
        }

        let writes = try #require(dataStore.lastAtomicWrite)
        #expect(writes.count == 7)
        for index in [2, 3] {
            guard let condition = condition(of: writes[index]) else {
                Issue.record("協賛本体と広告主参照を条件付きで保存していません。")
                return
            }
            #expect(hasExists(condition, ["pk"]))
            #expect(hasEquals(condition, ["content", "revision"], 4))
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
        let dataStore = DataStoreMock(writeAtomicallyHandler: { _ in })

        let committed = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().saveSponsorshipNotification(
                updatedRecord, replacing: oldRecord, expectedPurchaseSources: [],
                expectedSponsorships: [oldSponsorship],
                sponsorships: [updatedSponsorship]
            )
        }

        #expect(committed)
        let writes = try #require(dataStore.lastAtomicWrite)
        #expect(writes.count == 4)
        for index in [1, 2] {
            guard let condition = condition(of: writes[index]) else {
                Issue.record("返金対象の資格を条件付きで保存していません。")
                return
            }
            #expect(hasExists(condition, ["pk"]))
            #expect(hasEquals(condition, ["content", "revision"], 2))
        }
    }

    @Test("返金処理のtransactionは他の資格根拠取引の返金状態と順序も照合する")
    func sponsorshipRefundConditionChecksOtherPurchaseSources() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let current = PurchaseRecord(
            transactionId: "refund-current", originalTransactionId: "series-1",
            festivalId: "festival-1", editionId: "edition-2026",
            productId: "sponsorship.silver.annual", plan: .silver,
            purchasedAt: date, environment: "Sandbox", refundStatus: .active
        )
        let updated = PurchaseRecord(
            transactionId: current.transactionId, originalTransactionId: current.originalTransactionId,
            festivalId: current.festivalId, editionId: current.editionId,
            productId: current.productId, plan: .silver,
            purchasedAt: current.purchasedAt, environment: current.environment,
            refundStatus: .refunded, lastRefundEventSignedDate: date.addingTimeInterval(60)
        )
        let otherSource = PurchaseRecord(
            transactionId: "refund-source", originalTransactionId: current.originalTransactionId,
            festivalId: current.festivalId, editionId: current.editionId,
            productId: current.productId, plan: .silver,
            purchasedAt: date, environment: "Sandbox", refundStatus: .active
        )
        let sponsorship = Sponsorship(
            id: "opaque-silver", editionId: "edition-2026", name: "Silver",
            plan: .silver, grantedAt: date,
            sourceTransactionIds: [current.transactionId, otherSource.transactionId], revision: 4
        )
        let updatedSponsorship = Sponsorship(
            id: sponsorship.id, editionId: sponsorship.editionId, name: sponsorship.name,
            plan: sponsorship.plan, grantedAt: sponsorship.grantedAt,
            revokedAt: nil, sourceTransactionIds: sponsorship.sourceTransactionIds, revision: 5
        )
        let store = DataStoreMock(writeAtomicallyHandler: { _ in })

        _ = try await withDependencies {
            $0.dataStoreFactory = { store }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { store }
        } operation: {
            try await PurchaseRepository().saveSponsorshipNotification(
                updated, replacing: current, expectedPurchaseSources: [otherSource],
                expectedSponsorships: [sponsorship], sponsorships: [updatedSponsorship]
            )
        }

        let operations = try #require(store.lastAtomicWrite)
        let sourceCheck = try #require(operations.first { if case .conditionCheck = $0 { true } else { false } })
        guard case let .conditionCheck(keys, condition) = sourceCheck else {
            Issue.record("根拠取引のcondition checkがtransactionにありません。")
            return
        }
        #expect(keys["pk"] == "PURCHASE#refund-source")
        #expect(hasEquals(condition, ["content", "refundStatus"], PurchaseRefundStatus.active))
        #expect(hasNull(condition, ["content", "lastRefundEventSignedDate"]))
    }

    @Test("根拠取引が更新されていたら資格revisionが一致していても通知を再試行させる")
    func sponsorshipNotificationRetriesWhenSourceSnapshotIsStale() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let current = PurchaseRecord(
            transactionId: "notification-current", originalTransactionId: "series-1",
            festivalId: "festival-1", editionId: "edition-2026",
            productId: "sponsorship.silver.annual", plan: .silver,
            purchasedAt: date, environment: "Sandbox"
        )
        var updated = current
        updated.refundStatus = .refunded
        updated.lastRefundEventSignedDate = date.addingTimeInterval(120)
        let source = PurchaseRecord(
            transactionId: "notification-source", originalTransactionId: current.originalTransactionId,
            festivalId: current.festivalId, editionId: current.editionId,
            productId: current.productId, plan: .silver,
            purchasedAt: date, environment: "Sandbox"
        )
        var latestSource = source
        latestSource.refundStatus = .refunded
        latestSource.lastRefundEventSignedDate = date.addingTimeInterval(60)
        let expectedSponsorship = Sponsorship(
            id: "opaque-silver", editionId: "edition-2026", name: "Silver",
            plan: .silver, grantedAt: date,
            sourceTransactionIds: [current.transactionId, source.transactionId], revision: 4
        )
        let updatedSponsorship = Sponsorship(
            id: expectedSponsorship.id, editionId: expectedSponsorship.editionId,
            name: expectedSponsorship.name, plan: expectedSponsorship.plan,
            grantedAt: expectedSponsorship.grantedAt, revokedAt: date.addingTimeInterval(120),
            sourceTransactionIds: expectedSponsorship.sourceTransactionIds, revision: 5
        )
        let store = DataStoreMock(
            getHandler: { keys, _ in
                switch (keys["pk"] as? String, keys["sk"] as? String) {
                case ("PURCHASE#notification-current", "METADATA"):
                    return try encodeForDataStore(
                        Record(pk: "PURCHASE#notification-current", sk: "METADATA", content: current))
                case ("PURCHASE#notification-source", "METADATA"):
                    return try encodeForDataStore(
                        Record(pk: "PURCHASE#notification-source", sk: "METADATA", content: latestSource))
                case ("EDITION#edition-2026", "SPONSORSHIP#opaque-silver"):
                    return try encodeForDataStore(
                        Record(
                            pk: "EDITION#edition-2026", sk: "SPONSORSHIP#opaque-silver", content: expectedSponsorship))
                default: return nil
                }
            },
            writeAtomicallyHandler: { _ in throw TestError.intentional }
        )

        let committed = try await withDependencies {
            $0.dataStoreFactory = { store }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { store }
        } operation: {
            try await PurchaseRepository().saveSponsorshipNotification(
                updated, replacing: current, expectedPurchaseSources: [source],
                expectedSponsorships: [expectedSponsorship], sponsorships: [updatedSponsorship]
            )
        }

        #expect(!committed)
    }

    @Test("協賛購入のtransactionが競合し同じ取引が先に保存済みならfalseを返す")
    func sponsorshipPurchaseCollisionReturnsFalse() async throws {
        let record = sponsorshipRecord(transactionId: "duplicate-tx", originalTransactionId: "duplicate-series")
        let existing = sponsorshipRecord(transactionId: "duplicate-tx", originalTransactionId: "duplicate-series")
        let sponsorship = Sponsorship(
            id: "opaque-silver", editionId: "edition-2026", name: "Silver",
            plan: .silver, grantedAt: record.purchasedAt, sourceTransactionIds: [record.transactionId]
        )
        let history = PurchaseHistoryItem(
            transactionId: record.transactionId, productId: record.productId,
            purchasedAt: record.purchasedAt, plan: .silver,
            festivalId: "festival-1", editionId: "edition-2026"
        )
        let store = DataStoreMock(
            getHandler: { _, _ in
                try encodeForDataStore(Record(pk: "PURCHASE#duplicate-tx", sk: "METADATA", content: existing))
            },
            writeAtomicallyHandler: { _ in throw TestError.intentional }
        )

        let committed = try await withDependencies {
            $0.dataStoreFactory = { store }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { store }
        } operation: {
            try await PurchaseRepository().saveSponsorshipPurchase(
                record, replacing: nil, sponsorship: sponsorship,
                replacingSponsorship: nil, history: history, bindsTransactionSeries: true
            )
        }

        #expect(!committed)
    }

    @Test("協賛購入は既存の広告主資格・Silver系列・年額系列bindingとの競合を識別する")
    func sponsorshipPurchaseReturnsFalseForUniqueConflicts() async throws {
        func attempt(
            ownerId: String?, originalTransactionId: String, existingKey: String, existingSortKey: String,
            bindsSeries: Bool
        ) async throws -> Bool {
            let purchase = sponsorshipRecord(
                transactionId: "incoming-tx-\(originalTransactionId)",
                originalTransactionId: originalTransactionId, ownerId: ownerId
            )
            guard let plan = purchase.plan,
                let festivalId = purchase.festivalId,
                let editionId = purchase.editionId
            else {
                Issue.record("Sponsorship purchase fixture must include its plan, festival and edition")
                return false
            }
            let sponsorship = Sponsorship(
                id: "opaque-\(existingSortKey)", editionId: editionId, ownerId: ownerId,
                name: "Sponsor", plan: plan, grantedAt: purchase.purchasedAt,
                sourceTransactionIds: [purchase.transactionId]
            )
            let history = PurchaseHistoryItem(
                transactionId: purchase.transactionId, productId: purchase.productId,
                purchasedAt: purchase.purchasedAt, plan: plan,
                festivalId: festivalId, editionId: editionId
            )
            let store = DataStoreMock(
                getHandler: { keys, _ in
                    guard keys["pk"] as? String == existingKey,
                        keys["sk"] as? String == existingSortKey
                    else { return nil }
                    if ownerId != nil {
                        return try encodeForDataStore(
                            OwnerQualificationFixture(
                                pk: existingKey, sk: existingSortKey,
                                type: "SPONSORSHIPOWNERREFERENCE", id: "existing", content: sponsorship
                            ))
                    }
                    if existingSortKey != "BINDING" {
                        return try encodeForDataStore(
                            SilverSponsorshipUniqueFixture(
                                pk: existingKey, sk: existingSortKey,
                                type: "SILVERSPONSORSHIPREFERENCE", id: "existing",
                                content: PurchaseSeriesFixture(transactionId: "already-claimed")
                            ))
                    }
                    return try encodeForDataStore(
                        Record(
                            pk: existingKey, sk: existingSortKey,
                            type: "PURCHASESERIESBINDINGREFERENCE",
                            content: PurchaseSeriesFixture(transactionId: "already-claimed")
                        ))
                },
                writeAtomicallyHandler: { _ in throw TestError.intentional }
            )

            return try await withDependencies {
                $0.dataStoreFactory = { store }
                $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { store }
            } operation: {
                try await PurchaseRepository().saveSponsorshipPurchase(
                    purchase, replacing: nil, sponsorship: sponsorship,
                    replacingSponsorship: nil, history: history, bindsTransactionSeries: bindsSeries
                )
            }
        }

        #expect(
            try await attempt(
                ownerId: "owner-1", originalTransactionId: "owner-series",
                existingKey: "USER#owner-1", existingSortKey: "SPONSORSHIP#edition-2026", bindsSeries: false
            ) == false)
        #expect(
            try await attempt(
                ownerId: nil, originalTransactionId: "silver-series",
                existingKey: "EDITION#edition-2026", existingSortKey: "SILVER_SPONSORSHIP#silver-series",
                bindsSeries: false
            ) == false)
        #expect(
            try await attempt(
                ownerId: nil, originalTransactionId: "annual-series",
                existingKey: "PURCHASESERIES#annual-series", existingSortKey: "BINDING", bindsSeries: true
            ) == false)
    }

    @Test("協賛transaction失敗時に競合状態がなければ元のDBエラーを伝播する")
    func sponsorshipPurchasePropagatesUnrelatedTransactionFailure() async {
        let purchase = sponsorshipRecord(transactionId: "failed-tx", originalTransactionId: "failed-series")
        let sponsorship = Sponsorship(
            id: "failed-silver", editionId: "edition-2026", name: "Silver", plan: .silver,
            grantedAt: purchase.purchasedAt, sourceTransactionIds: [purchase.transactionId]
        )
        let history = PurchaseHistoryItem(
            transactionId: purchase.transactionId, productId: purchase.productId,
            purchasedAt: purchase.purchasedAt, plan: .silver,
            festivalId: "festival-1", editionId: "edition-2026"
        )
        let store = DataStoreMock(
            getHandler: { _, _ in nil },
            writeAtomicallyHandler: { _ in throw TestError.intentional }
        )

        await #expect(throws: TestError.intentional) {
            try await withDependencies {
                $0.dataStoreFactory = { store }
                $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { store }
            } operation: {
                try await PurchaseRepository().saveSponsorshipPurchase(
                    purchase, replacing: nil, sponsorship: sponsorship,
                    replacingSponsorship: nil, history: history, bindsTransactionSeries: true
                )
            }
        }
    }

    @Test("協賛更新transaction失敗後にqualification revisionが進んでいればfalseを返す")
    func sponsorshipPurchaseReturnsFalseForStaleQualification() async throws {
        let purchase = sponsorshipRecord(
            transactionId: "new-owner-tx", originalTransactionId: "owner-series", ownerId: "owner-1")
        let oldSponsorship = Sponsorship(
            id: "owner-sponsor", editionId: "edition-2026", ownerId: "owner-1", name: "Sponsor",
            plan: .gold, grantedAt: purchase.purchasedAt, sourceTransactionIds: ["old-tx"], revision: 2
        )
        let store = DataStoreMock(
            getHandler: { keys, _ in
                guard keys["pk"] as? String == "EDITION#edition-2026" else { return nil }
                let latest = Sponsorship(
                    id: oldSponsorship.id, editionId: oldSponsorship.editionId, ownerId: oldSponsorship.ownerId,
                    name: oldSponsorship.name, plan: oldSponsorship.plan, grantedAt: oldSponsorship.grantedAt,
                    sourceTransactionIds: oldSponsorship.sourceTransactionIds, revision: 3
                )
                return try encodeForDataStore(
                    Record(pk: "EDITION#edition-2026", sk: "SPONSORSHIP#owner-sponsor", content: latest))
            },
            writeAtomicallyHandler: { _ in throw TestError.intentional }
        )
        let history = PurchaseHistoryItem(
            transactionId: purchase.transactionId, productId: purchase.productId,
            purchasedAt: purchase.purchasedAt, plan: .gold,
            festivalId: "festival-1", editionId: "edition-2026"
        )

        let committed = try await withDependencies {
            $0.dataStoreFactory = { store }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { store }
        } operation: {
            try await PurchaseRepository().saveSponsorshipPurchase(
                purchase, replacing: nil,
                sponsorship: Sponsorship(
                    id: oldSponsorship.id, editionId: oldSponsorship.editionId, ownerId: oldSponsorship.ownerId,
                    name: oldSponsorship.name, plan: oldSponsorship.plan, grantedAt: oldSponsorship.grantedAt,
                    sourceTransactionIds: ["old-tx", purchase.transactionId], revision: 3
                ), replacingSponsorship: oldSponsorship, history: history, bindsTransactionSeries: false
            )
        }

        #expect(!committed)
    }

    @Test("返金通知では更新資格の件数不一致をtransaction前に拒否する")
    func sponsorshipNotificationRejectsMismatchedQualificationUpdates() async {
        let record = sponsorshipRecord(transactionId: "notification-tx", originalTransactionId: "notification-series")
        let sponsorship = Sponsorship(
            id: "opaque-silver", editionId: "edition-2026", name: "Silver",
            plan: .silver, grantedAt: record.purchasedAt
        )
        let store = DataStoreMock()

        await #expect(throws: Error.internalServerError("協賛資格の更新対象が一致しません。")) {
            try await withDependencies {
                $0.dataStoreFactory = { store }
                $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { store }
            } operation: {
                try await PurchaseRepository().saveSponsorshipNotification(
                    record, replacing: nil, expectedPurchaseSources: [],
                    expectedSponsorships: [], sponsorships: [sponsorship]
                )
            }
        }
        #expect(store.lastAtomicWrite == nil)
    }

    @Test("根拠取引に直近返金通知日時がある場合はその値も条件照合する")
    func purchaseSourceConditionChecksRefundEventDate() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let record = sponsorshipRecord(transactionId: "current-tx", originalTransactionId: "series-1")
        let source = PurchaseRecord(
            transactionId: "source-tx", originalTransactionId: "series-1",
            festivalId: record.festivalId, editionId: record.editionId,
            productId: record.productId, plan: .silver,
            purchasedAt: date, environment: "Sandbox",
            lastRefundEventSignedDate: date
        )
        let store = DataStoreMock(writeAtomicallyHandler: { _ in })

        _ = try await withDependencies {
            $0.dataStoreFactory = { store }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { store }
        } operation: {
            try await PurchaseRepository().saveSponsorshipNotification(
                record, replacing: nil, expectedPurchaseSources: [source],
                expectedSponsorships: [], sponsorships: []
            )
        }

        let operations = try #require(store.lastAtomicWrite)
        guard
            case let .conditionCheck(_, condition) = try #require(
                operations.first(where: {
                    if case .conditionCheck = $0 { true } else { false }
                }))
        else {
            Issue.record("根拠取引のcondition checkがtransactionにありません。")
            return
        }
        #expect(hasEquals(condition, ["content", "lastRefundEventSignedDate"], date))
        #expect(!hasNull(condition, ["content", "lastRefundEventSignedDate"]))
    }

    @Test("購入付与は台帳・店舗履歴・Credit を一つの transaction にまとめる")
    func grantWritesAllRecordsAtomically() async throws {
        let record = makeRecord()
        let credit = CreditAccount(storeId: "store-1", balance: 100)
        let dataStore = DataStoreMock(writeAtomicallyHandler: { _ in })
        let credits = CreditRepositorySpy(account: credit)

        let committed = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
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
        guard let writes = dataStore.lastAtomicWrite else {
            Issue.record("購入の transaction が記録されていません。")
            return
        }
        #expect(writes.count == 3)
        guard let purchaseCondition = condition(of: writes[0]),
            let historyCondition = condition(of: writes[1]),
            let balanceCondition = condition(of: writes[2])
        else {
            Issue.record("購入・履歴・Credit の3操作が transaction に含まれていません。")
            return
        }
        #expect(hasAbsent(purchaseCondition, ["pk"]))
        #expect(hasAbsent(historyCondition, ["pk"]))
        #expect(hasEquals(balanceCondition, ["content", "balance"], 100))
    }

    @Test("transaction が既存購入と Credit 競合を検出した場合は二重付与しない")
    func grantReturnsFalseWhenTransactionWasAlreadyApplied() async throws {
        let record = makeRecord()
        let credit = CreditAccount(storeId: "store-1", balance: 600, lastPurchasedAt: record.purchasedAt)
        let existingRecord = try JSONEncoder().encode(
            Record(
                pk: "PURCHASE#\(record.transactionId)",
                sk: "METADATA",
                content: record
            ))
        let dataStore = DataStoreMock(
            getHandler: { _, _ in existingRecord },
            writeAtomicallyHandler: { _ in throw TestError.intentional }
        )
        let credits = CreditRepositorySpy(account: credit)

        let committed = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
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
        #expect(dataStore.lastAtomicWrite?.count == 3)
    }

    @Test("購入transaction失敗後にCredit残高が変わっていたら再試行する")
    func grantReturnsFalseWhenCreditChanged() async throws {
        let record = makeRecord()
        let expectedCredit = CreditAccount(storeId: "store-1", balance: 100)
        let latestCredit = CreditAccount(storeId: "store-1", balance: 90)
        let dataStore = DataStoreMock(
            getHandler: { _, _ in nil },
            writeAtomicallyHandler: { _ in throw TestError.intentional }
        )
        let credits = CreditRepositorySpy(account: latestCredit)

        let committed = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
            $0[CreditRepositoryKey.self] = credits
        } operation: {
            try await PurchaseRepository().grant(
                record, replacing: nil, credit: expectedCredit,
                newBalance: 600, newLastPurchasedAt: record.purchasedAt
            )
        }

        #expect(!committed)
    }

    @Test("購入transactionの失敗が競合でなければDBエラーを伝播する")
    func grantPropagatesUnrelatedTransactionFailure() async {
        let record = makeRecord()
        let credit = CreditAccount(storeId: "store-1", balance: 100)
        let dataStore = DataStoreMock(
            getHandler: { _, _ in nil },
            writeAtomicallyHandler: { _ in throw TestError.intentional }
        )

        await #expect(throws: TestError.intentional) {
            try await withDependencies {
                $0.dataStoreFactory = { dataStore }
                $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
                $0[CreditRepositoryKey.self] = CreditRepositorySpy(account: credit)
            } operation: {
                try await PurchaseRepository().grant(
                    record, replacing: nil, credit: credit,
                    newBalance: 600, newLastPurchasedAt: record.purchasedAt
                )
            }
        }
    }

    @Test("返金状態の更新と Credit 減算は一つの条件付き transaction で確定する")
    func refundNotificationUpdatesPurchaseAndCreditAtomically() async throws {
        var oldRecord = makeRecord()
        let priorRefundDate = Date(timeIntervalSince1970: 1_700_000_050)
        oldRecord.lastRefundEventSignedDate = priorRefundDate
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
        let dataStore = DataStoreMock(writeAtomicallyHandler: { _ in })
        let credits = CreditRepositorySpy(account: credit)

        let committed = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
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
        guard let writes = dataStore.lastAtomicWrite,
            writes.count == 2,
            let purchaseCondition = condition(of: writes[0]),
            let balanceCondition = condition(of: writes[1])
        else {
            Issue.record("返金状態と Credit 更新が同一 transaction にありません。")
            return
        }
        #expect(
            hasEquals(
                purchaseCondition, ["content", "lastRefundEventSignedDate"], priorRefundDate))
        #expect(hasEquals(balanceCondition, ["content", "balance"], credit.balance))
    }
    @Test("transactionIdから購入台帳を強整合読み取りする")
    func getFetchesPurchaseByExactKey() async throws {
        let record = makeRecord()
        var readKeys: [String: Codable] = [:]
        let dataStore = DataStoreMock(getHandler: { keys, _ in
            readKeys = keys
            return try encodeForDataStore(
                Record(
                    pk: "PURCHASE#transaction-1", sk: "METADATA", content: record
                ))
        })

        let fetched = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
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
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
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
        let dataStore = DataStoreMock(writeAtomicallyHandler: { _ in })

        let inserted = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().createRefundMarker(marker)
        }

        #expect(inserted)
        let writes = try #require(dataStore.lastAtomicWrite)
        #expect(writes.count == 1)
        guard let condition = condition(of: writes[0]) else {
            Issue.record("返金マーカーがPutではない")
            return
        }
        #expect(hasAbsent(condition, ["pk"]))
    }

    @Test("既存マーカーが競合した場合は再作成せずfalseを返す")
    func existingRefundMarkerIsIdempotent() async throws {
        let marker = makeRecord()
        let dataStore = DataStoreMock(
            getHandler: { _, _ in
                try encodeForDataStore(
                    Record(
                        pk: "PURCHASE#transaction-1", sk: "METADATA", content: marker
                    ))
            },
            writeAtomicallyHandler: { _ in throw TestError.intentional }
        )

        let inserted = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().createRefundMarker(marker)
        }

        #expect(!inserted)
    }

    @Test("既存の未付与レコードを付与する際は返金日時も楽観ロック条件へ入れる")
    func grantWithPriorRefundDateChecksPriorVersion() async throws {
        var prior = makeRecord()
        prior.creditGranted = false
        let priorRefundDate = Date(timeIntervalSince1970: 1_700_000_100)
        prior.lastRefundEventSignedDate = priorRefundDate
        let credit = CreditAccount(storeId: "store-1", balance: 0)
        let dataStore = DataStoreMock(writeAtomicallyHandler: { _ in })

        let updated = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().grant(
                makeRecord(), replacing: prior, credit: credit,
                newBalance: 500, newLastPurchasedAt: prior.purchasedAt
            )
        }

        #expect(updated)
        let writes = try #require(dataStore.lastAtomicWrite)
        guard let condition = condition(of: writes[0]) else {
            Issue.record("購入台帳の更新がPutではない")
            return
        }
        #expect(hasEquals(condition, ["content", "lastRefundEventSignedDate"], priorRefundDate))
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
                $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
            } operation: {
                try await PurchaseRepository().grant(
                    record, replacing: nil,
                    credit: CreditAccount(storeId: "store-1", balance: 0),
                    newBalance: 500, newLastPurchasedAt: record.purchasedAt
                )
            }
        }
        #expect(dataStore.lastAtomicWrite == nil)
    }

    @Test("通知処理の競合でより新しい台帳が存在すれば古い更新を諦める")
    func outdatedNotificationCannotOverwriteNewerPurchase() async throws {
        let old = makeRecord()
        var latest = old
        latest.refundStatus = .refunded
        let dataStore = DataStoreMock(
            getHandler: { _, _ in
                try encodeForDataStore(
                    Record(
                        pk: "PURCHASE#transaction-1", sk: "METADATA", content: latest
                    ))
            },
            writeAtomicallyHandler: { _ in throw TestError.intentional }
        )

        let applied = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().applyNotification(
                old, replacing: old, credit: nil, newBalance: nil
            )
        }
        #expect(!applied)
        #expect(dataStore.lastAtomicWrite?.count == 1)
    }

    @Test("返金transaction失敗後にCredit残高が変わっていたら古い残高更新を諦める")
    func notificationReturnsFalseWhenCreditChanged() async throws {
        let old = makeRecord()
        var updated = old
        updated.refundStatus = .refunded
        let expectedCredit = CreditAccount(storeId: "store-1", balance: 100)
        let dataStore = DataStoreMock(
            getHandler: { _, _ in
                try encodeForDataStore(Record(pk: "PURCHASE#transaction-1", sk: "METADATA", content: old))
            },
            writeAtomicallyHandler: { _ in throw TestError.intentional }
        )

        let applied = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
            $0[CreditRepositoryKey.self] = CreditRepositorySpy(account: CreditAccount(storeId: "store-1", balance: 90))
        } operation: {
            try await PurchaseRepository().applyNotification(
                updated, replacing: old, credit: expectedCredit, newBalance: 0
            )
        }

        #expect(!applied)
    }

    @Test("返金transaction失敗が購入・Credit競合でなければDBエラーを伝播する")
    func notificationPropagatesUnrelatedTransactionFailure() async {
        let old = makeRecord()
        var updated = old
        updated.refundStatus = .refunded
        let credit = CreditAccount(storeId: "store-1", balance: 100)
        let dataStore = DataStoreMock(
            getHandler: { _, _ in
                try encodeForDataStore(Record(pk: "PURCHASE#transaction-1", sk: "METADATA", content: old))
            },
            writeAtomicallyHandler: { _ in throw TestError.intentional }
        )

        await #expect(throws: TestError.intentional) {
            try await withDependencies {
                $0.dataStoreFactory = { dataStore }
                $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
                $0[CreditRepositoryKey.self] = CreditRepositorySpy(account: credit)
            } operation: {
                try await PurchaseRepository().applyNotification(
                    updated, replacing: old, credit: credit, newBalance: 0
                )
            }
        }
    }

    @Test("既存台帳の存在しないマーカー作成失敗は元のDB障害を伝播する")
    func refundMarkerPersistsDatabaseErrors() async {
        let dataStore = DataStoreMock(
            getHandler: { _, _ in nil },
            writeAtomicallyHandler: { _ in throw TestError.intentional }
        )
        await #expect(throws: TestError.intentional) {
            try await withDependencies {
                $0.dataStoreFactory = { dataStore }
                $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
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
        let dataStore = DataStoreMock(writeAtomicallyHandler: { _ in })

        let applied = try await withDependencies {
            $0.dataStoreFactory = { dataStore }
            $0.limitedMonetaryPurchaseTransactionDataStoreFactory = { dataStore }
        } operation: {
            try await PurchaseRepository().applyNotification(
                updated, replacing: prior,
                credit: CreditAccount(storeId: "store-1", balance: 10),
                newBalance: 10
            )
        }

        #expect(applied)
        let writes = try #require(dataStore.lastAtomicWrite)
        #expect(writes.count == 1)
        guard let condition = condition(of: writes[0]) else {
            Issue.record("返金通知の更新がPutではない")
            return
        }
        #expect(hasNull(condition, ["content", "lastRefundEventSignedDate"]))
    }

}

private func makeRecord() -> PurchaseRecord {
    PurchaseRecord(
        transactionId: "transaction-1",
        storeId: "store-1",
        appAccountToken: UUID.fixture("00000000-0000-0000-0000-000000000001"),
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

private func condition(of operation: PurchaseTransactionOperation) -> PurchaseTransactionCondition? {
    guard case let .put(_, condition) = operation else { return nil }
    return condition
}

private func hasAbsent(_ condition: PurchaseTransactionCondition, _ path: [String]) -> Bool {
    condition.predicates.contains { predicate in
        guard case let .absent(actualPath) = predicate else { return false }
        return actualPath == path
    }
}

private func hasExists(_ condition: PurchaseTransactionCondition, _ path: [String]) -> Bool {
    condition.predicates.contains { predicate in
        guard case let .exists(actualPath) = predicate else { return false }
        return actualPath == path
    }
}

private func hasNull(_ condition: PurchaseTransactionCondition, _ path: [String]) -> Bool {
    condition.predicates.contains { predicate in
        guard case let .isNull(actualPath) = predicate else { return false }
        return actualPath == path
    }
}

private func hasEquals<Value: Equatable>(
    _ condition: PurchaseTransactionCondition?, _ path: [String], _ value: Value
) -> Bool {
    guard let condition else { return false }
    return condition.predicates.contains { predicate in
        guard case let .equals(actualPath, actualValue) = predicate else { return false }
        return actualPath == path && (actualValue as? Value) == value
    }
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

private func isOwnerPurchaseKey(_ condition: QueryCondition, ownerId: String) -> Bool {
    guard case let .equals(field, value) = condition,
        let value = value as? String
    else { return false }
    return field == "pk" && value == "USER#\(ownerId)"
}

private func isPurchaseHistoryPrefix(_ condition: QueryCondition) -> Bool {
    guard case let .beginsWith(field, prefix) = condition,
        let prefix = prefix as? String
    else { return false }
    return field == "sk" && prefix == "PURCHASE#"
}

private struct PurchaseSeriesFixture: Entity, Identifiable {
    let transactionId: String
    var id: String { transactionId }
}

private struct OwnerQualificationFixture: RecordProtocol {
    typealias Content = Sponsorship
    let pk: String
    let sk: String
    let type: String
    let id: String
    let content: Sponsorship
}

private struct SilverSponsorshipUniqueFixture: RecordProtocol {
    typealias Content = PurchaseSeriesFixture
    let pk: String
    let sk: String
    let type: String
    let id: String
    let content: PurchaseSeriesFixture
}
