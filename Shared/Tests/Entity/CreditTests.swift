import Foundation
import Shared
import Testing

struct CreditTests {
    @Test("PurchaseRecord は取引系列・年度・契約期限と返金状態を独立して保持する")
    func purchaseRecordRoundTripsSponsorshipFields() throws {
        let record = PurchaseRecord(
            transactionId: "transaction-1",
            storeId: nil,
            appAccountToken: nil,
            productId: "sponsorship.silver",
            creditedAmount: 0,
            purchasedAt: Date(timeIntervalSince1970: 1_700_000_000),
            environment: "Sandbox",
            refundStatus: .refunded,
            refundDeductedCredits: 0,
            lastRefundEventSignedDate: Date(timeIntervalSince1970: 1_700_000_050),
            refundedAt: Date(timeIntervalSince1970: 1_700_000_100),
            originalTransactionId: "original-1",
            festivalId: "festival-1",
            editionId: "edition-2027",
            plan: .silver,
            expiresAt: Date(timeIntervalSince1970: 1_731_536_000)
        )

        let data = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(PurchaseRecord.self, from: data)

        #expect(decoded == record)
        #expect(decoded.storeId == nil)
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

    @Test("既存PurchaseRecordの新規任意項目がないJSONをdecodeできる")
    func legacyPurchaseRecordDecodesWithNilSponsorshipFields() throws {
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

        #expect(decoded.originalTransactionId == nil)
        #expect(decoded.editionId == nil)
        #expect(decoded.plan == nil)
    }
}
