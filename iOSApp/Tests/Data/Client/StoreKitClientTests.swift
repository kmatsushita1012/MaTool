import Foundation
import Testing
@testable import iOSApp

struct StoreKitClientTests {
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
