import Foundation
import StoreKit
import Testing
@testable import iOSApp

struct StoreKitClientTests {
    @Test("StoreKitの商品種別を当年度・年額・対象外に変換する")
    func mapsStoreKitProductKinds() {
        #expect(StoreKitClient.kind(for: .nonRenewable) == .nonRenewingSubscription)
        #expect(StoreKitClient.kind(for: .autoRenewable) == .autoRenewableSubscription)
        #expect(StoreKitClient.kind(for: .consumable) == .other)
        #expect(StoreKitClient.kind(for: .nonConsumable) == .other)
    }

    @Test("StoreKitの購読期間単位を商品カタログ用の値へ変換する")
    func mapsSubscriptionPeriodUnits() {
        #expect(StoreKitClient.subscriptionPeriodUnit(for: .day) == .day)
        #expect(StoreKitClient.subscriptionPeriodUnit(for: .week) == .week)
        #expect(StoreKitClient.subscriptionPeriodUnit(for: .month) == .month)
        #expect(StoreKitClient.subscriptionPeriodUnit(for: .year) == .year)
    }

    @Test("取引情報は元系列・商品・Token・期限・返金日時を保持する")
    func preservesVerifiedTransactionMetadata() {
        let token = UUID()
        let expiration = Date(timeIntervalSince1970: 1_800_000_000)
        let revocation = Date(timeIntervalSince1970: 1_700_000_000)
        let transaction = StoreKitTransactionInfo(
            transactionId: "tx", signedTransactionInfo: "signed", appAccountToken: token,
            originalTransactionId: "original", productId: "sponsorship.gold.annual",
            expirationDate: expiration, revocationDate: revocation
        )

        #expect(transaction.transactionId == "tx")
        #expect(transaction.originalTransactionId == "original")
        #expect(transaction.productId == "sponsorship.gold.annual")
        #expect(transaction.appAccountToken == token)
        #expect(transaction.expirationDate == expiration)
        #expect(transaction.revocationDate == revocation)
    }
}
