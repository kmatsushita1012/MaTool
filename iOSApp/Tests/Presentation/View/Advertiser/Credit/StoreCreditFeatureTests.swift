import ComposableArchitecture
import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct StoreCreditFeatureTests {
    @Test("商品選択・初回履歴読込・表示件数の上限を検証する")
    @MainActor
    func productSelectionAndHistoryPagination() async {
        let products = makeProducts()
        let history = (0..<15).map { makeHistory(id: "tx-\($0)", amount: $0) }
        let usecase = StoreCreditUsecaseSpy(products: products, history: history)
        let store = makeStore(initial: makeState(products: products)) {
            $0.storeCreditUsecase = usecase
        }
        store.exhaustivity = .off

        #expect(store.state.selectedProduct == products[0])
        await store.send(.productSelected(products[1].id)) {
            $0.selectedProductID = products[1].id
        }
        #expect(store.state.selectedProduct == products[1])
        await store.send(.productSelected("missing"))
        await store.send(.onAppear) { $0.isHistoryLoading = true }
        await store.receive(.historyReceived(.success(history))) {
            $0.isHistoryLoading = false
            $0.hasLoadedHistory = true
            $0.purchaseHistory = history
        }
        #expect(store.state.visiblePurchaseHistory.count == 10)
        await store.send(.loadMoreHistoryTapped) { $0.visibleHistoryCount = 15 }
        await store.send(.loadMoreHistoryTapped)
        #expect(store.state.visiblePurchaseHistory.count == 15)
        await store.send(.onAppear)
        #expect(await usecase.calls() == [.history("store")])
        await store.finish()
    }

    @Test("履歴取得失敗と購入結果を状態へ反映する")
    @MainActor
    func historyFailureAndPurchaseOutcomes() async {
        let error = AppError.be(.network("offline"))
        var initial = makeState(products: makeProducts())
        initial.isHistoryLoading = true
        let store = makeStore(initial: initial)

        await store.send(.historyReceived(.failure(error))) {
            $0.isHistoryLoading = false
            $0.alert = AlertFeature.error("購入履歴を取得できませんでした。\n\(error.message)")
        }
        await store.send(
            .purchaseReceived(
                .success(
                    StoreCreditPurchaseCompletion(
                        result: .completed(PurchaseResult(transactionId: "tx", creditedAmount: 500, balance: 750)),
                        balance: CreditAccount(storeId: "store", balance: 750),
                        history: [makeHistory(id: "tx", amount: 500)]
                    )))
        ) {
            $0.isPurchasing = false
            $0.purchasingProductID = nil
            $0.balance = CreditAccount(storeId: "store", balance: 750)
            $0.purchaseHistory = [makeHistory(id: "tx", amount: 500)]
            $0.hasLoadedHistory = true
            $0.alert = AlertFeature.success("500ptを追加しました。")
        }
        await store.send(.alert(.presented(.okTapped))) { $0.alert = nil }
        await store.send(.purchaseReceived(.success(StoreCreditPurchaseCompletion(result: .pending)))) {
            $0.isPurchasing = false
            $0.purchasingProductID = nil
            $0.alert = AlertFeature.success("購入の確認を待っています。")
        }
        await store.send(.purchaseReceived(.success(StoreCreditPurchaseCompletion(result: .cancelled))))
        await store.send(.purchaseReceived(.failure(error))) {
            $0.isPurchasing = false
            $0.purchasingProductID = nil
            $0.alert = AlertFeature.error("購入を確定できませんでした。\n\(error.message)")
        }
        await store.send(.alert(.dismiss)) { $0.alert = nil }
        await store.finish()
    }

    @Test("購入操作は登録済み商品とIdle状態でのみ実行する")
    @MainActor
    func purchaseGuardAndCompletedPurchaseRefreshFailure() async {
        let products = makeProducts()
        let result = PurchaseResult(transactionId: "tx", creditedAmount: 500, balance: 500)
        let usecase = StoreCreditUsecaseSpy(
            products: products,
            balanceFailure: AppError.be(.network("offline")),
            history: [],
            purchaseResult: .completed(result)
        )
        let store = makeStore(initial: makeState(products: products)) {
            $0.storeCreditUsecase = usecase
        }
        store.exhaustivity = .off

        await store.send(.purchaseTapped("missing"))
        await store.send(.purchaseTapped(products[0].id)) {
            $0.isPurchasing = true
            $0.purchasingProductID = products[0].id
        }
        await store.receive(
            .purchaseReceived(
                .success(
                    StoreCreditPurchaseCompletion(
                        result: .completed(result),
                        balance: CreditAccount(storeId: "store", balance: result.balance),
                        history: [],
                        refreshErrorMessage: "購入は完了しましたが、残高または購入履歴を更新できませんでした。"
                    )))
        ) {
            $0.isPurchasing = false
            $0.purchasingProductID = nil
            $0.balance = CreditAccount(storeId: "store", balance: result.balance)
            $0.purchaseHistory = []
            $0.hasLoadedHistory = true
            $0.alert = AlertFeature.error("購入は完了しましたが、残高または購入履歴を更新できませんでした。")
        }
        #expect(
            await usecase.calls() == [
                .purchase("store", products[0].id), .balance("store"), .history("store"),
            ])
        await store.finish()
    }

    @Test("購入復元の取消・成功・更新失敗・API失敗を処理する")
    @MainActor
    func restoreOutcomesAndGuards() async {
        let error = AppError.be(.network("offline"))
        let cancelledUsecase = StoreCreditUsecaseSpy(shouldRestore: false)
        let cancelledStore = makeStore(
            initial: makeState(),
            dependencies: {
                $0.storeCreditUsecase = cancelledUsecase
            })
        cancelledStore.exhaustivity = .off
        await cancelledStore.send(.restoreTapped) { $0.isRestoring = true }
        await cancelledStore.receive(.restoreReceived(.success(.cancelled))) {
            $0.isRestoring = false
        }
        #expect(await cancelledUsecase.calls() == [.restore("store")])

        let balance = CreditAccount(storeId: "store", balance: 500)
        let history = [makeHistory(id: "restored", amount: 500)]
        let usecase = StoreCreditUsecaseSpy(balance: balance, history: history, shouldRestore: true)
        let store = makeStore(
            initial: makeState(),
            dependencies: {
                $0.storeCreditUsecase = usecase
            })
        store.exhaustivity = .off
        await store.send(.restoreTapped) { $0.isRestoring = true }
        await store.receive(
            .restoreReceived(
                .success(
                    .restored(
                        StoreCreditRestoreCompletion(
                            balance: balance, history: history, refreshErrorMessage: nil
                        ))))
        ) {
            $0.isRestoring = false
            $0.balance = balance
            $0.purchaseHistory = history
            $0.hasLoadedHistory = true
            $0.alert = AlertFeature.success("購入情報を同期しました。")
        }

        await store.send(.restoreTapped) { $0.isRestoring = true }
        await store.send(
            .restoreReceived(
                .success(
                    .restored(
                        StoreCreditRestoreCompletion(
                            balance: nil, history: nil, refreshErrorMessage: "購入情報の同期後に残高または購入履歴を更新できませんでした。"
                        ))))
        ) {
            $0.isRestoring = false
            $0.alert = AlertFeature.error("購入情報の同期後に残高または購入履歴を更新できませんでした。")
        }
        await store.send(.restoreReceived(.failure(error))) {
            $0.isRestoring = false
            $0.alert = AlertFeature.error("購入情報を同期できませんでした。\n\(error.message)")
        }
        await cancelledStore.finish()
        await store.finish()
    }

    @Test("履歴取得中と復元中の再操作を無視する")
    @MainActor
    func loadingAndRestoringGuards() async {
        var initial = makeState()
        initial.isHistoryLoading = true
        initial.isRestoring = true
        let usecase = StoreCreditUsecaseSpy()
        let store = makeStore(initial: initial) {
            $0.storeCreditUsecase = usecase
        }

        await store.send(.onAppear)
        await store.send(.productSelected(makeProducts()[0].id))
        await store.send(.purchaseTapped(makeProducts()[0].id))
        await store.send(.restoreTapped)
        #expect(await usecase.calls().isEmpty)
        await store.finish()
    }

    private func makeStore(
        initial: StoreCreditFeature.State,
        dependencies: (inout DependencyValues) -> Void = { _ in }
    ) -> TestStore<StoreCreditFeature.State, StoreCreditFeature.Action> {
        TestStore(initialState: initial) {
            StoreCreditFeature()
        } withDependencies: {
            $0.installTestSpies()
            dependencies(&$0)
        }
    }

    private func makeState(products: [StoreCreditProduct] = []) -> StoreCreditFeature.State {
        StoreCreditFeature.State(
            store: makeStoreModel(),
            balance: CreditAccount(storeId: "store", balance: 100),
            storeCreditCatalog: Shared(value: StoreCreditProductCatalog(products: products))
        )
    }

    private func makeProducts() -> [StoreCreditProduct] {
        [
            StoreCreditProduct(id: "credit-500", displayName: "500", description: "", displayPrice: "¥500"),
            StoreCreditProduct(id: "credit-1000", displayName: "1000", description: "", displayPrice: "¥1,000"),
        ]
    }

    private func makeHistory(id: String, amount: Int) -> PurchaseHistoryItem {
        PurchaseHistoryItem(
            transactionId: id, productId: "credit-500", creditedAmount: amount,
            purchasedAt: Date(timeIntervalSince1970: TimeInterval(amount))
        )
    }

    private func makeStoreModel() -> AdvertiserStore {
        Store(
            id: "store", festivalId: "festival", ownerId: "owner",
            purchaseAccountToken: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "Shop", businessHours: "10:00-18:00"
        )
    }
}
