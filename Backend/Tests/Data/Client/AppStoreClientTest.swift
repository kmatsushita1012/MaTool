import AppStoreServerLibrary
import Foundation
import Testing
@testable import Backend

struct AppStoreClientTest {
    @Test("購入JWTの巨大整数ヘッダーはJWTKitの解析前に拒否する")
    func rejectsUnsafePurchaseHeaderBeforeJWTKitParsing() async {
        let signedTransactionInfo = "eyJhbGciOiJIUzI1NiIsIngiOjFlMzAwfQ.eyJzdWIiOiIxMjMifQ.invalid"

        await #expect(throws: Error.badRequest("Apple の購入署名の形式が不正です。")) {
            try await AppStoreClient().verifyPurchase(signedTransactionInfo: signedTransactionInfo)
        }
    }

    @Test("通知JWTの巨大整数ヘッダーはJWTKitの解析前に拒否する")
    func rejectsUnsafeNotificationHeaderBeforeJWTKitParsing() async {
        let signedPayload = "eyJhbGciOiJIUzI1NiIsIngiOjFlMzAwfQ.eyJzdWIiOiIxMjMifQ.invalid"

        await #expect(throws: Error.badRequest("Apple の通知署名の形式が不正です。")) {
            try await AppStoreClient().verifyNotification(signedPayload: signedPayload)
        }
    }

    @Test("JWTヘッダー文字列内の数字は許可し、JSON数値は拒否する")
    func validatesJSONNumbersOutsideHeaderStrings() throws {
        let header = Data(#"{"alg":"ES256","kid":"key-\"123","x5c":["cert-456"]}"#.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let validSignedData = "\(header).eyJzdWIiOiIxMjMifQ.signature"
        let unsafeSignedData = "eyJhbGciOiJIUzI1NiIsIngiOjFlMzAwfQ.eyJzdWIiOiIxMjMifQ.invalid"

        #expect(AppStoreSignedDataHeaderValidator.isSafe(validSignedData))
        #expect(!AppStoreSignedDataHeaderValidator.isSafe(unsafeSignedData))
    }

    @Test("JWTヘッダーはコンパクト形式とサイズ上限を満たす必要がある")
    func rejectsMalformedOrOversizedSignedDataHeader() {
        let oversizedHeader = String(
            repeating: "A", count: AppStoreSignedDataHeaderValidator.maximumEncodedHeaderLength + 1)
        #expect(!AppStoreSignedDataHeaderValidator.isSafe("not-a-jws"))
        #expect(!AppStoreSignedDataHeaderValidator.isSafe("\(oversizedHeader).payload.signature"))
    }

    @Test("JWTヘッダーの深くネストした配列・オブジェクトはJWTKitの解析前に拒否する")
    func rejectsDeeplyNestedJSONContainersBeforeJWTKitParsing() async {
        let nestingDepth = AppStoreSignedDataHeaderValidator.maximumJSONNestingDepth
        let nestedArray =
            String(repeating: "[", count: nestingDepth) + "null"
            + String(repeating: "]", count: nestingDepth)
        let nestedObject =
            String(repeating: "{\"x\":", count: nestingDepth) + "null"
            + String(repeating: "}", count: nestingDepth)
        let headers = [
            "{\"alg\":\"ES256\",\"x\":\(nestedArray)}",
            "{\"alg\":\"ES256\",\"x\":\(nestedObject)}"
        ]

        for headerJSON in headers {
            let signedData = makeSignedData(headerJSON: headerJSON)
            #expect(!AppStoreSignedDataHeaderValidator.isSafe(signedData))
            await #expect(throws: Error.badRequest("Apple の購入署名の形式が不正です。")) {
                try await AppStoreClient().verifyPurchase(signedTransactionInfo: signedData)
            }
        }
    }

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
            transactionResults: [signedTransactionJWS: .valid(transaction)],
            renewalInfoResults: [signedRenewalJWS: .valid(renewalInfo)]
        )

        let purchases = try await verifiedSubscriptions(response: statusResponse(), verifier: verifier)

        let purchase = try #require(purchases.first)
        #expect(purchases.count == 1)
        #expect(purchase.transactionId == "transaction-1")
        #expect(purchase.originalTransactionId == "series-1")
        #expect(purchase.expiresAt == Date(timeIntervalSince1970: 1_000))
        #expect(purchase.entitlementExpiresAt == gracePeriodExpiresAt)
        #expect(await verifier.signedTransactions == [signedTransactionJWS])
        #expect(await verifier.signedRenewalInfos == [signedRenewalJWS])
    }

    @Test("購読状態の取引ヘッダーを検証器より先に検査する")
    func verifiedSubscriptionsRejectsUnsafeTransactionHeaderBeforeVerifier() async throws {
        let unsafeTransactionJWS = "eyJhbGciOiJIUzI1NiIsIngiOjFlMzAwfQ.eyJzdWIiOiIxMjMifQ.invalid"
        let verifier = AppStoreSignedDataVerifierSpy(transactionResults: [:], renewalInfoResults: [:])

        await #expect(throws: Error.internalServerError("Apple の現在の購入情報の形式が不正です。")) {
            _ = try await verifiedSubscriptions(
                response: statusResponse(signedTransactionInfo: unsafeTransactionJWS), verifier: verifier)
        }

        #expect(await verifier.signedTransactions.isEmpty)
    }

    @Test("猶予期間ヘッダーを検証器より先に検査する")
    func verifiedSubscriptionsRejectsUnsafeRenewalHeaderBeforeVerifier() async throws {
        let unsafeRenewalJWS = "eyJhbGciOiJIUzI1NiIsIngiOjFlMzAwfQ.eyJzdWIiOiIxMjMifQ.invalid"
        let verifier = AppStoreSignedDataVerifierSpy(
            transactionResults: [signedTransactionJWS: .valid(verifiedTransaction())],
            renewalInfoResults: [:]
        )

        await #expect(throws: Error.internalServerError("Apple の猶予期間情報の形式が不正です。")) {
            _ = try await verifiedSubscriptions(
                response: statusResponse(signedRenewalInfo: unsafeRenewalJWS), verifier: verifier)
        }

        #expect(await verifier.signedRenewalInfos.isEmpty)
    }

    @Test("Billing Grace Periodの署名検証失敗を資格付与に使わない")
    func verifiedSubscriptionsRejectsInvalidRenewalJWS() async throws {
        let verifier = AppStoreSignedDataVerifierSpy(
            transactionResults: [signedTransactionJWS: .valid(verifiedTransaction())],
            renewalInfoResults: [:]
        )
        let invalidRenewalJWS = makeSignedData(headerJSON: #"{"alg":"ES256","kid":"invalid"}"#)

        await #expect(throws: Error.internalServerError("Apple の猶予期間情報を検証できませんでした。")) {
            _ = try await verifiedSubscriptions(
                response: statusResponse(signedRenewalInfo: invalidRenewalJWS), verifier: verifier)
        }

        #expect(await verifier.signedRenewalInfos == [invalidRenewalJWS])
    }

    @Test("Billing Grace Periodの署名済み系列または環境が異なれば拒否する")
    func verifiedSubscriptionsRejectsMismatchedRenewalInfo() async throws {
        let renewals = [
            verifiedRenewalInfo(originalTransactionId: "different-series"),
            verifiedRenewalInfo(environment: .production)
        ]

        for renewal in renewals {
            let verifier = AppStoreSignedDataVerifierSpy(
                transactionResults: [signedTransactionJWS: .valid(verifiedTransaction())],
                renewalInfoResults: [signedRenewalJWS: .valid(renewal)]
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
            transactionResults: [signedTransactionJWS: .valid(verifiedTransaction())],
            renewalInfoResults: [signedRenewalJWS: .valid(renewalInfo)]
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
            transactionResults: [signedTransactionJWS: .valid(transaction)],
            renewalInfoResults: [:]
        )

        let purchases = try await verifiedSubscriptions(
            response: statusResponse(status: .active, includeRenewalInfo: false), verifier: verifier)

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

    private func makeSignedData(headerJSON: String) -> String {
        let encodedHeader = Data(headerJSON.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "\(encodedHeader).eyJzdWIiOiIxMjMifQ.signature"
    }

    private var signedTransactionJWS: String {
        makeSignedData(headerJSON: #"{"alg":"ES256","kid":"transaction"}"#)
    }

    private var signedRenewalJWS: String {
        makeSignedData(headerJSON: #"{"alg":"ES256","kid":"renewal"}"#)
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
        signedTransactionInfo: String? = nil,
        signedRenewalInfo: String? = nil,
        includeRenewalInfo: Bool = true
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
                            signedTransactionInfo: signedTransactionInfo ?? signedTransactionJWS,
                            signedRenewalInfo: includeRenewalInfo ? (signedRenewalInfo ?? signedRenewalJWS) : nil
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
