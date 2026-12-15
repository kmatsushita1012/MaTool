import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct StoreCreditUsecaseTests {
    @Test("商品・残高・履歴を対応する依存へ委譲する")
    func forwardsReadOperations() async throws {
        let store = makeStore()
        let products = [StoreCreditProduct(id: "credit-500", displayName: "500", description: "", displayPrice: "¥500")]
        let account = CreditAccount(storeId: store.id, balance: 250)
        let history = [
            PurchaseHistoryItem(
                transactionId: "tx", productId: "credit-500", creditedAmount: 500, purchasedAt: .distantPast)
        ]
        let storeKit = StoreKitClientSpy(
            products: [StoreKitProductInfo(id: "credit-500", displayName: "500", description: "", displayPrice: "¥500")]
        )
        let fetcher = CreditDataFetcherSpy(balance: account, history: history)
        let usecase = withDependencies {
            $0[StoreKitClientKey.self] = storeKit
            $0[CreditDataFetcherKey.self] = fetcher
        } operation: {
            StoreCreditUsecase()
        }

        #expect(try await usecase.loadProducts() == products)
        #expect(try await usecase.loadBalance(storeId: store.id) == account)
        #expect(try await usecase.loadHistory(storeId: store.id) == history)
        #expect(await fetcher.calls() == [.balance(store.id), .history(store.id)])
    }

    @Test("購入結果のキャンセルと保留を支払い状態のまま返す")
    func mapsCancelledAndPendingPurchaseResults() async throws {
        let store = makeStore()
        let cancelled = try await purchaseOutcome(.cancelled, store: store)
        let pending = try await purchaseOutcome(.pending, store: store)

        #expect(cancelled.result == .cancelled)
        #expect(pending.result == .pending)
        #expect(await cancelled.storeKit.finishedTransactionIDs.isEmpty)
        #expect(await pending.credit.calls().isEmpty)
    }

    @Test("購入済み取引を請求し成功後にStoreKit取引を確定する")
    func claimsPurchasedTransactionBeforeFinishing() async throws {
        let store = makeStore()
        let transaction = StoreKitTransactionInfo(
            transactionId: "tx", signedTransactionInfo: "jws", appAccountToken: store.purchaseAccountToken)
        let purchase = PurchaseResult(transactionId: "tx", creditedAmount: 500, balance: 750)
        let storeKit = StoreKitClientSpy(purchaseOutcome: .purchased(transaction))
        let fetcher = CreditDataFetcherSpy(balance: CreditAccount(storeId: store.id, balance: 0), purchase: purchase)
        let usecase = withDependencies {
            $0[StoreKitClientKey.self] = storeKit
            $0[CreditDataFetcherKey.self] = fetcher
        } operation: {
            StoreCreditUsecase()
        }

        #expect(try await usecase.purchase(store: store, productId: "credit-500") == .completed(purchase))
        #expect(await storeKit.purchases.count == 1)
        #expect(await fetcher.calls() == [.claim(store.id, "jws")])
        #expect(await storeKit.finishedTransactionIDs == ["tx"])
    }

    @Test("購入請求の失敗時は取引を確定しない")
    func keepsTransactionUnfinishedWhenClaimFails() async {
        let store = makeStore()
        let transaction = StoreKitTransactionInfo(
            transactionId: "tx", signedTransactionInfo: "jws", appAccountToken: store.purchaseAccountToken)
        let error = AppError.be(.network("offline"))
        let storeKit = StoreKitClientSpy(purchaseOutcome: .purchased(transaction))
        let fetcher = CreditDataFetcherSpy(balance: CreditAccount(storeId: store.id, balance: 0), failure: error)
        let usecase = withDependencies {
            $0[StoreKitClientKey.self] = storeKit
            $0[CreditDataFetcherKey.self] = fetcher
        } operation: {
            StoreCreditUsecase()
        }

        await #expect(throws: error) { try await usecase.purchase(store: store, productId: "credit-500") }
        #expect(await storeKit.finishedTransactionIDs.isEmpty)
    }

    @Test("復元キャンセルはfalseを返し成功時は未完了購入を復旧する")
    func restoresUnfinishedPurchasesOnlyAfterSynchronization() async throws {
        let store = makeStore()
        let transaction = StoreKitTransactionInfo(
            transactionId: "restored", signedTransactionInfo: "restored-jws",
            appAccountToken: store.purchaseAccountToken, productId: "credit-500"
        )
        let cancelledStoreKit = StoreKitClientSpy(shouldSynchronize: false, transactions: [transaction])
        let cancelledFetcher = CreditDataFetcherSpy(balance: CreditAccount(storeId: store.id, balance: 0))
        let cancelledUsecase = withDependencies {
            $0[StoreKitClientKey.self] = cancelledStoreKit
            $0[CreditDataFetcherKey.self] = cancelledFetcher
        } operation: {
            StoreCreditUsecase()
        }
        #expect(try await cancelledUsecase.restorePurchases(for: store) == false)
        #expect(await cancelledFetcher.calls().isEmpty)

        let storeKit = StoreKitClientSpy(shouldSynchronize: true, transactions: [transaction])
        let fetcher = CreditDataFetcherSpy(balance: CreditAccount(storeId: store.id, balance: 0))
        let usecase = withDependencies {
            $0[StoreKitClientKey.self] = storeKit
            $0[CreditDataFetcherKey.self] = fetcher
        } operation: {
            StoreCreditUsecase()
        }
        #expect(try await usecase.restorePurchases(for: store))
        #expect(await fetcher.calls() == [.claim(store.id, "restored-jws")])
        #expect(await storeKit.finishedTransactionIDs == ["restored"])
    }

    @Test("複数店舗の未完了購入をアカウントトークンで照合して復旧する")
    func recoversUnfinishedPurchasesForMatchingStores() async {
        let firstStore = makeStore()
        let secondStore = Store(
            id: "another-store", festivalId: "festival", ownerId: "owner",
            purchaseAccountToken: UUID.fixture("00000000-0000-0000-0000-000000000002"),
            name: "Another shop", businessHours: "10:00-18:00"
        )
        let firstTransaction = StoreKitTransactionInfo(
            transactionId: "first-transaction", signedTransactionInfo: "first-jws",
            appAccountToken: firstStore.purchaseAccountToken, productId: "credit-500"
        )
        let secondTransaction = StoreKitTransactionInfo(
            transactionId: "second-transaction", signedTransactionInfo: "second-jws",
            appAccountToken: secondStore.purchaseAccountToken, productId: "credit-500"
        )
        let unrelatedTransaction = StoreKitTransactionInfo(
            transactionId: "unrelated-transaction", signedTransactionInfo: "unrelated-jws",
            appAccountToken: UUID.fixture("00000000-0000-0000-0000-000000000003"),
            productId: "credit-500"
        )
        let storeKit = StoreKitClientSpy(transactions: [
            firstTransaction, unrelatedTransaction, secondTransaction
        ])
        let fetcher = CreditDataFetcherSpy(balance: CreditAccount(storeId: firstStore.id, balance: 0))
        let usecase = withDependencies {
            $0[StoreKitClientKey.self] = storeKit
            $0[CreditDataFetcherKey.self] = fetcher
        } operation: {
            StoreCreditUsecase()
        }

        await usecase.recoverUnfinishedPurchases(for: [firstStore, secondStore])

        #expect(
            await fetcher.calls() == [
                .claim(firstStore.id, "first-jws"),
                .claim(secondStore.id, "second-jws")
            ])
        #expect(await storeKit.finishedTransactionIDs == ["first-transaction", "second-transaction"])
    }

    private func purchaseOutcome(
        _ outcome: StoreKitPurchaseOutcome,
        store: Store
    ) async throws -> (result: StoreCreditPurchaseResult, storeKit: StoreKitClientSpy, credit: CreditDataFetcherSpy) {
        let storeKit = StoreKitClientSpy(purchaseOutcome: outcome)
        let credit = CreditDataFetcherSpy(balance: CreditAccount(storeId: store.id, balance: 0))
        let usecase = withDependencies {
            $0[StoreKitClientKey.self] = storeKit
            $0[CreditDataFetcherKey.self] = credit
        } operation: {
            StoreCreditUsecase()
        }
        return (try await usecase.purchase(store: store, productId: "credit-500"), storeKit, credit)
    }
}

private func makeStore() -> Store {
    Store(
        id: "store", festivalId: "festival", ownerId: "owner",
        purchaseAccountToken: UUID.fixture("00000000-0000-0000-0000-000000000001"),
        name: "Shop", businessHours: "10:00-18:00"
    )
}
