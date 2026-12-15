import Foundation
import Testing
@testable import Backend

struct AppStoreClientTest {
    @Test("検証済み取引は系列・期限を保持しappAccountTokenなしのSilverを表せる")
    func verifiedPurchaseSupportsAnonymousSubscription() {
        let expiresAt = Date(timeIntervalSince1970: 2_000)
        let purchase = VerifiedPurchase(
            transactionId: "transaction-1",
            originalTransactionId: "original-1",
            appAccountToken: nil,
            productId: "sponsorship.silver.annual",
            purchasedAt: Date(timeIntervalSince1970: 1_000),
            expiresAt: expiresAt,
            environment: "Sandbox",
            revocationDate: nil,
            isConsumable: false
        )

        #expect(purchase.originalTransactionId == "original-1")
        #expect(purchase.appAccountToken == nil)
        #expect(purchase.expiresAt == expiresAt)
        #expect(!purchase.isConsumable)
    }

    @Test("購読開始・更新・返金・返金取消を別の通知種別として表す")
    func notificationTypesCoverSubscriptionLifecycle() {
        let types: [VerifiedPurchaseNotificationType] = [
            .subscribed, .didRenew, .refund, .refundReversed,
        ]

        #expect(types == [.subscribed, .didRenew, .refund, .refundReversed])
        #expect(types.allSatisfy { $0 != .other })
    }
}
