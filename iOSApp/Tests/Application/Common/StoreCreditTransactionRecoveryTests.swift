import Foundation
import Shared
import Testing
@testable import iOSApp

struct StoreCreditTransactionRecoveryTests {
    @Test("一致する店舗の未完了購入は請求後に確定する")
    func claimsAndFinishesMatchingTransaction() async {
        let store = makeStore()
        let transaction = StoreKitTransactionInfo(
            transactionId: "tx", signedTransactionInfo: "jws", appAccountToken: store.purchaseAccountToken,
            productId: "credit-500"
        )
        let storeKit = StoreKitClientSpy(transactions: [transaction])
        let credit = CreditDataFetcherSpy(balance: CreditAccount(storeId: store.id, balance: 0))

        await recoverUnfinishedStoreCreditPurchases(
            for: [store], storeKitClient: storeKit, creditDataFetcher: credit,
            legacyProductIDs: ["credit-500", "credit-1000"]
        )

        #expect(await credit.calls() == [.claim(store.id, "jws")])
        #expect(await storeKit.finishedTransactionIDs == ["tx"])
    }

    @Test("店舗トークンのない取引と一致しない取引は無視する")
    func ignoresTransactionsWithoutMatchingStore() async {
        let store = makeStore()
        let transactions = [
            StoreKitTransactionInfo(
                transactionId: "no-token", signedTransactionInfo: "a", appAccountToken: nil, productId: "credit-500"),
            StoreKitTransactionInfo(
                transactionId: "unknown", signedTransactionInfo: "b", appAccountToken: UUID(), productId: "credit-500"),
        ]
        let storeKit = StoreKitClientSpy(transactions: transactions)
        let credit = CreditDataFetcherSpy(balance: CreditAccount(storeId: store.id, balance: 0))

        await recoverUnfinishedStoreCreditPurchases(
            for: [store], storeKitClient: storeKit, creditDataFetcher: credit,
            legacyProductIDs: ["credit-500", "credit-1000"]
        )

        #expect(await credit.calls().isEmpty)
        #expect(await storeKit.finishedTransactionIDs.isEmpty)
    }

    @Test("請求失敗時は後で再試行できるよう取引を確定しない")
    func keepsFailedClaimUnfinished() async {
        let store = makeStore()
        let transaction = StoreKitTransactionInfo(
            transactionId: "tx", signedTransactionInfo: "jws", appAccountToken: store.purchaseAccountToken,
            productId: "credit-500"
        )
        let storeKit = StoreKitClientSpy(transactions: [transaction])
        let credit = CreditDataFetcherSpy(
            balance: CreditAccount(storeId: store.id, balance: 0), failure: .be(.network("offline")))

        await recoverUnfinishedStoreCreditPurchases(
            for: [store], storeKitClient: storeKit, creditDataFetcher: credit,
            legacyProductIDs: ["credit-500", "credit-1000"]
        )

        #expect(await credit.calls() == [.claim(store.id, "jws")])
        #expect(await storeKit.finishedTransactionIDs.isEmpty)
    }
}

private func makeStore() -> Store {
    Store(
        id: "store", festivalId: "festival", ownerId: "owner",
        purchaseAccountToken: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        name: "Shop", businessHours: "10:00-18:00"
    )
}
