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
            .subscribed, .didRenew, .refund, .refundReversed
        ]

        #expect(types == [.subscribed, .didRenew, .refund, .refundReversed])
        #expect(types.allSatisfy { $0 != .other })
    }
}
