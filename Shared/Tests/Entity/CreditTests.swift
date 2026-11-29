import Foundation
import Shared
import Testing

struct CreditTests {
    @Test("PurchaseRecord は取引系列・年度・契約期限と返金状態を独立して保持する")
    func purchaseRecordRoundTripsSponsorshipFields() throws {
        let record = PurchaseRecord(
            transactionId: "transaction-1",
            originalTransactionId: "original-1",
            ownerId: nil,
            appAccountToken: nil,
            festivalId: "festival-1",
            editionId: "edition-2027",
            productId: "sponsorship.silver",
            plan: .silver,
            purchasedAt: Date(timeIntervalSince1970: 1_700_000_000),
            expiresAt: Date(timeIntervalSince1970: 1_731_536_000),
            environment: "Sandbox",
            refundStatus: .refunded,
            lastRefundEventSignedDate: Date(timeIntervalSince1970: 1_700_000_050),
            refundedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )

        let data = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(PurchaseRecord.self, from: data)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(decoded == record)
        #expect(decoded.ownerId == nil)
        #expect(decoded.originalTransactionId == "original-1")
        #expect(decoded.plan == SponsorshipPlan.silver)
        #expect(object["storeId"] == nil)
        #expect(object["creditedAmount"] == nil)
        #expect(object["creditGranted"] == nil)
        #expect(object["refundDeductedCredits"] == nil)
        #expect(decoded.editionId == "edition-2027")
        #expect(decoded.expiresAt != nil)
        #expect(decoded.lastRefundEventSignedDate != nil)
        #expect(decoded.refundedAt != nil)
    }

    @Test("PurchaseHistoryItem は協賛プランと対象年度をOptionalで保持する")
    func purchaseHistoryRoundTripsSponsorshipFields() throws {
        let item = PurchaseHistoryItem(
            transactionId: "transaction-1",
            productId: "sponsorship.gold",
            creditedAmount: 0,
            purchasedAt: Date(timeIntervalSince1970: 1_700_000_000),
            festivalId: "festival-1",
            editionId: "edition-2027",
            plan: .gold
        )

        #expect(try JSONDecoder().decode(PurchaseHistoryItem.self, from: JSONEncoder().encode(item)) == item)
    }

    @Test("確定済み協賛の購入履歴はFestival・Edition・planを保持する")
    func confirmedSponsorshipHistoryRoundTrips() throws {
        let item = PurchaseHistoryItem(
            transactionId: "transaction-2",
            productId: "sponsorship.gold.yearly",
            purchasedAt: Date(timeIntervalSince1970: 1_700_000_000),
            plan: .gold,
            festivalId: "festival-2",
            editionId: "edition-2027"
        )
        let data = try JSONEncoder().encode(item)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(try JSONDecoder().decode(PurchaseHistoryItem.self, from: data) == item)
        #expect(object["creditedAmount"] == nil)
        #expect(item.plan == SponsorshipPlan.gold)
        #expect(item.festivalId == "festival-2")
        #expect(item.editionId == "edition-2027")
    }

    @Test("既存PurchaseRecordの新規任意項目がないJSONをdecodeできる")
    func legacyPurchaseRecordDecodesWithTransactionAsOriginalID() throws {
        let record = PurchaseRecord(
            transactionId: "transaction-1",
            storeId: "store-1",
            appAccountToken: nil,
            productId: "credit-500",
            creditedAmount: 500,
            purchasedAt: Date(timeIntervalSince1970: 1_700_000_000),
            environment: "Sandbox"
        )
        let data = try JSONEncoder().encode(record)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "originalTransactionId")
        object.removeValue(forKey: "festivalId")
        object.removeValue(forKey: "editionId")
        object.removeValue(forKey: "plan")
        object.removeValue(forKey: "expiresAt")

        let decoded = try JSONDecoder().decode(
            PurchaseRecord.self,
            from: JSONSerialization.data(withJSONObject: object)
        )

        #expect(decoded.originalTransactionId == "transaction-1")
        #expect(decoded.editionId == nil)
        #expect(decoded.plan == nil)
    }

    @Test("通知先行レコードは広告主・Festival・Edition未確定を表現する")
    func unboundNotificationRecordKeepsScopeOptional() throws {
        let record = PurchaseRecord(
            transactionId: "transaction-2",
            originalTransactionId: "original-2",
            ownerId: nil,
            appAccountToken: nil,
            productId: "sponsorship.gold",
            plan: .gold,
            purchasedAt: Date(timeIntervalSince1970: 1_700_000_000),
            environment: "Sandbox"
        )
        let decoded = try JSONDecoder().decode(PurchaseRecord.self, from: JSONEncoder().encode(record))

        #expect(decoded.ownerId == nil)
        #expect(decoded.festivalId == nil)
        #expect(decoded.editionId == nil)
        #expect(decoded.originalTransactionId == "original-2")
    }

    @Test("広告主の購入はownerId・Token・取引系列・期限を保持する")
    func advertiserPurchaseRecordRoundTrips() throws {
        let token = UUID(uuidString: "D2719A17-0F90-4B15-8B90-21C5D54D3253")!
        let record = PurchaseRecord(
            transactionId: "transaction-3",
            originalTransactionId: "original-3",
            ownerId: "advertiser-sub-3",
            appAccountToken: token,
            festivalId: "festival-3",
            editionId: "edition-2027",
            productId: "sponsorship.platinum.yearly",
            plan: .platinum,
            purchasedAt: Date(timeIntervalSince1970: 1_700_000_000),
            expiresAt: Date(timeIntervalSince1970: 1_731_536_000),
            environment: "Sandbox"
        )
        let decoded = try JSONDecoder().decode(PurchaseRecord.self, from: JSONEncoder().encode(record))

        #expect(decoded.ownerId == "advertiser-sub-3")
        #expect(decoded.appAccountToken == token)
        #expect(decoded.plan == SponsorshipPlan.platinum)
        #expect(decoded.expiresAt == record.expiresAt)
        #expect(decoded.originalTransactionId == "original-3")
    }
}
