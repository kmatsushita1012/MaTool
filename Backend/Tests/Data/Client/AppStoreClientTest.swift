import AppStoreServerLibrary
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

    @Test("Billing Grace Period応答の署名済み更新情報から猶予期限を保持する")
    func verifiedSubscriptionsUsesVerifiedGracePeriodExpiry() async throws {
        let token = UUID()
        let gracePeriodExpiresAt = Date(timeIntervalSince1970: 2_000)
        let transaction = verifiedTransaction(appAccountToken: token)
        let renewalInfo = verifiedRenewalInfo(gracePeriodExpiresAt: gracePeriodExpiresAt)
        let verifier = AppStoreSignedDataVerifierSpy(
            transactionResults: ["transaction-jws": .valid(transaction)],
            renewalInfoResults: ["renewal-jws": .valid(renewalInfo)]
        )

        let purchases = try await verifiedSubscriptions(response: statusResponse(), verifier: verifier)

        let purchase = try #require(purchases.first)
        #expect(purchases.count == 1)
        #expect(purchase.transactionId == "transaction-1")
        #expect(purchase.originalTransactionId == "series-1")
        #expect(purchase.expiresAt == Date(timeIntervalSince1970: 1_000))
        #expect(purchase.entitlementExpiresAt == gracePeriodExpiresAt)
        #expect(await verifier.signedTransactions == ["transaction-jws"])
        #expect(await verifier.signedRenewalInfos == ["renewal-jws"])
    }

    @Test("Billing Grace Periodの署名検証失敗を資格付与に使わない")
    func verifiedSubscriptionsRejectsInvalidRenewalJWS() async throws {
        let verifier = AppStoreSignedDataVerifierSpy(
            transactionResults: ["transaction-jws": .valid(verifiedTransaction())],
            renewalInfoResults: [:]
        )

        await #expect(throws: Error.internalServerError("Apple の猶予期間情報を検証できませんでした。")) {
            _ = try await verifiedSubscriptions(
                response: statusResponse(signedRenewalInfo: "invalid-renewal-jws"), verifier: verifier)
        }

        #expect(await verifier.signedRenewalInfos == ["invalid-renewal-jws"])
    }

    @Test("Billing Grace Periodの署名済み系列または環境が異なれば拒否する")
    func verifiedSubscriptionsRejectsMismatchedRenewalInfo() async throws {
        let renewals = [
            verifiedRenewalInfo(originalTransactionId: "different-series"),
            verifiedRenewalInfo(environment: .production)
        ]

        for renewal in renewals {
            let verifier = AppStoreSignedDataVerifierSpy(
                transactionResults: ["transaction-jws": .valid(verifiedTransaction())],
                renewalInfoResults: ["renewal-jws": .valid(renewal)]
            )

            await #expect(throws: Error.conflict("Apple の猶予期間情報が購入情報と一致しません。")) {
                _ = try await verifiedSubscriptions(response: statusResponse(), verifier: verifier)
            }
        }
    }

    @Test("猶予期限がないBilling Grace Period応答を拒否する")
    func verifiedSubscriptionsRejectsMissingGracePeriodExpiry() async throws {
        let renewalInfo = verifiedRenewalInfo(gracePeriodExpiresAt: nil)
        let verifier = AppStoreSignedDataVerifierSpy(
            transactionResults: ["transaction-jws": .valid(verifiedTransaction())],
            renewalInfoResults: ["renewal-jws": .valid(renewalInfo)]
        )

        await #expect(throws: Error.conflict("Apple の猶予期間情報が購入情報と一致しません。")) {
            _ = try await verifiedSubscriptions(response: statusResponse(), verifier: verifier)
        }
    }

    @Test("Appleの契約状態応答でbundleIdが一致しなければ拒否する")
    func verifiedSubscriptionsRejectsMismatchedResponseBundleId() async throws {
        let verifier = AppStoreSignedDataVerifierSpy(transactionResults: [:], renewalInfoResults: [:])

        await #expect(throws: Error.internalServerError("Apple から現在の契約状態を取得できませんでした。")) {
            _ = try await verifiedSubscriptions(
                response: statusResponse(bundleId: "com.other"), verifier: verifier)
        }

        #expect(await verifier.signedTransactions.isEmpty)
        #expect(await verifier.signedRenewalInfos.isEmpty)
    }

    @Test("通常のactive応答は署名済み取引の期限を有効期限として返す")
    func verifiedSubscriptionsUsesTransactionExpiryForActiveStatus() async throws {
        let expiresAt = Date(timeIntervalSince1970: 3_000)
        let transaction = verifiedTransaction(expiresAt: expiresAt)
        let verifier = AppStoreSignedDataVerifierSpy(
            transactionResults: ["transaction-jws": .valid(transaction)],
            renewalInfoResults: [:]
        )

        let purchases = try await verifiedSubscriptions(
            response: statusResponse(status: .active, signedRenewalInfo: nil), verifier: verifier)

        #expect(purchases.first?.expiresAt == expiresAt)
        #expect(purchases.first?.entitlementExpiresAt == expiresAt)
        #expect(await verifier.signedRenewalInfos.isEmpty)
    }

    @Test("購読開始・更新・返金・返金取消を別の通知種別として表す")
    func notificationTypesCoverSubscriptionLifecycle() {
        let types: [VerifiedPurchaseNotificationType] = [
            .subscribed, .didRenew, .refund, .refundReversed
        ]

        #expect(types == [.subscribed, .didRenew, .refund, .refundReversed])
        #expect(types.allSatisfy { $0 != .other })
    }

    private func verifiedSubscriptions(
        response: StatusResponse,
        verifier: AppStoreSignedDataVerifierSpy
    ) async throws -> [VerifiedPurchase] {
        try await AppStoreClient().verifiedSubscriptions(
            response: response,
            originalTransactionId: "series-1",
            environment: "Sandbox",
            config: AdvertisingEnvironment(
                environment: [
                    "APP_STORE_ENVIRONMENT": "sandbox",
                    "APP_STORE_BUNDLE_ID": "com.example",
                    "APP_STORE_APP_ID": "1234"
                ]
            ),
            verifyTransaction: { await verifier.verifyTransaction($0) },
            verifyRenewalInfo: { await verifier.verifyRenewalInfo($0) }
        )
    }

    private func statusResponse(
        status: Status = .billingGracePeriod,
        bundleId: String = "com.example",
        signedRenewalInfo: String? = "renewal-jws"
    ) -> StatusResponse {
        StatusResponse(
            environment: .sandbox,
            bundleId: bundleId,
            appAppleId: 1234,
            data: [
                SubscriptionGroupIdentifierItem(
                    subscriptionGroupIdentifier: "group-1",
                    lastTransactions: [
                        LastTransactionsItem(
                            status: status,
                            originalTransactionId: "series-1",
                            signedTransactionInfo: "transaction-jws",
                            signedRenewalInfo: signedRenewalInfo
                        )
                    ]
                )
            ]
        )
    }

    private func verifiedTransaction(
        appAccountToken: UUID? = nil,
        expiresAt: Date = Date(timeIntervalSince1970: 1_000)
    ) -> JWSTransactionDecodedPayload {
        JWSTransactionDecodedPayload(
            originalTransactionId: "series-1",
            transactionId: "transaction-1",
            bundleId: "com.example",
            productId: "sponsorship.gold.annual",
            purchaseDate: Date(timeIntervalSince1970: 500),
            expiresDate: expiresAt,
            quantity: 1,
            type: .autoRenewableSubscription,
            appAccountToken: appAccountToken,
            environment: .sandbox
        )
    }

    private func verifiedRenewalInfo(
        originalTransactionId: String = "series-1",
        environment: AppStoreEnvironment = .sandbox,
        gracePeriodExpiresAt: Date? = Date(timeIntervalSince1970: 2_000)
    ) -> JWSRenewalInfoDecodedPayload {
        JWSRenewalInfoDecodedPayload(
            originalTransactionId: originalTransactionId,
            gracePeriodExpiresDate: gracePeriodExpiresAt,
            environment: environment
        )
    }
}
