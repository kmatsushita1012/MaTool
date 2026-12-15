import ComposableArchitecture
import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct StoreDashboardFeatureTests {
    @Test("初回の残高取得成功と失敗を処理し、重複取得を防ぐ")
    @MainActor
    func loadsCreditBalanceOnce() async {
        let balance = CreditAccount(storeId: "store", balance: 500)
        let credit = StoreCreditUsecaseSpy(balance: balance)
        let store = makeTestStore(initial: makeState(), credit: credit)
        store.exhaustivity = .off

        await store.send(.onAppear) { $0.isBalanceLoading = true }
        await store.receive(.balanceReceived(.success(balance))) {
            $0.isBalanceLoading = false
            $0.balance = balance
            $0.hasPurchasedCredits = balance.lastPurchasedAt != nil
        }
        await store.send(.onAppear)
        #expect(await credit.calls() == [.balance("store")])
        await store.send(.balanceReceived(.failure(.be(.network("offline"))))) {
            $0.isBalanceLoading = false
            $0.alert = AlertFeature.error("クレジット残高を取得できませんでした。\noffline")
        }
        await store.finish()
    }

    @Test("広告画像・クレジット・店舗編集画面を開く")
    @MainActor
    func opensStoreDestinations() async {
        let storeModel = makeStore()
        var initial = makeState(store: storeModel)
        initial.balance = CreditAccount(storeId: storeModel.id, balance: 100)
        let store = makeTestStore(initial: initial)
        store.exhaustivity = .off

        await store.send(.bannerTapped)
        #expect(store.state.destination?.storeAdImage?.selectedMode == .banner)
        await store.send(.interstitialTapped)
        #expect(store.state.destination?.storeAdImage?.selectedMode == .interstitial)
        await store.send(.creditTapped)
        #expect(store.state.destination?.credit?.balance == initial.balance)
        await store.send(.editTapped)
        #expect(store.state.destination?.storeEdit?.store == storeModel)
        await store.finish()
    }

    @Test("店舗の広告停止を保存し、失敗時は変更前の値へ戻す")
    @MainActor
    func pauseChangePersistsAndRollsBack() async {
        let original = makeStore()
        var paused = original
        paused.ownerPaused = true
        let fetcher = StoreDataFetcherSpy(stores: [original], response: paused)
        let initial = makeState(store: original)
        let store = makeTestStore(initial: initial, dataFetcher: fetcher)
        store.exhaustivity = .off

        await store.send(.ownerPausedChanged(true)) {
            $0.store.ownerPaused = true
            $0.ownerPausedBeforeUpdate = false
            $0.isPauseUpdating = true
        }
        await store.receive(.pauseReceived(.success(paused))) {
            $0.isPauseUpdating = false
            $0.ownerPausedBeforeUpdate = nil
            $0.store = paused
        }
        #expect(await fetcher.calls().last == .update(original.id))

        let error = AppError.be(.network("offline"))
        var rollbackState = makeState(store: paused)
        rollbackState.store.ownerPaused = false
        rollbackState.ownerPausedBeforeUpdate = true
        rollbackState.isPauseUpdating = true
        let rollbackStore = makeTestStore(initial: rollbackState)
        await rollbackStore.send(.pauseReceived(.failure(error))) {
            $0.isPauseUpdating = false
            $0.store.ownerPaused = true
            $0.ownerPausedBeforeUpdate = nil
            $0.alert = AlertFeature.error("広告配信状態を更新できませんでした。\n\(error.message)")
        }
        #expect(rollbackStore.state.store.ownerPaused)
        await store.finish()
        await rollbackStore.finish()
    }

    @Test("広告画像の保存結果と店舗編集結果を親状態へ反映する")
    @MainActor
    func imageAndStoreSaveOutcomes() async {
        let original = makeStore()
        var state = makeState(store: original)
        state.destination = .storeAdImage(
            ImageEditFeature.State(
                targetType: .store, targetID: original.id,
                image: ImagePath(light: original.bannerImagePath, dark: original.interstitialImagePath),
                selectedMode: .banner
            ))
        let store = makeTestStore(initial: state)
        store.exhaustivity = .off
        let updated = makeStore(name: "Updated")
        let error = AppError.be(.network("offline"))

        await store.send(.adImagesSaveReceived(.failure(error)))
        #expect(store.state.destination?.storeAdImage?.alert == AlertFeature.error("画像の保存に失敗しました。\n\(error.message)"))
        await store.send(.adImagesSaveReceived(.success(updated)))
        #expect(store.state.store == updated)
        #expect(store.state.destination == nil)

        var editState = makeState(store: original)
        editState.destination = .storeEdit(StoreEditFeature.State(store: original, festivals: [festival()]))
        let editStore = makeTestStore(initial: editState)
        await editStore.send(.destination(.presented(.storeEdit(.saveReceived(.success(.updated(updated))))))) {
            $0.store = updated
            $0.destination = nil
        }
        await store.finish()
        await editStore.finish()
    }

    @Test("広告画像はアップロード完了後に保存し、閉じる操作は編集先を破棄する")
    @MainActor
    func savesCompletedStoreAdImageAndClosesEditor() async {
        let original = makeStore()
        var editor = makeImageEditor(store: original, draft: .replaced(path: "new-banner", jpegData: Data([1])))
        var initial = makeState(store: original)
        initial.destination = .storeAdImage(editor)
        var updated = original
        updated.bannerImagePath = "new-banner"
        let fetcher = StoreDataFetcherSpy(response: updated)
        let store = makeTestStore(initial: initial, dataFetcher: fetcher)
        store.exhaustivity = .off

        editor.isSaving = true
        await store.send(.destination(.presented(.storeAdImage(.saveTapped)))) {
            $0.destination = .storeAdImage(editor)
        }
        await store.receive(.adImagesSaveReceived(.success(updated))) {
            $0.store = updated
            $0.destination = nil
        }
        #expect(await fetcher.calls() == [.update(original.id)])
        await store.finish()

        var closingState = makeState(store: original)
        closingState.destination = .storeAdImage(makeImageEditor(store: original))
        let closeStore = makeTestStore(initial: closingState)
        await closeStore.send(.destination(.presented(.storeAdImage(.closeTapped)))) {
            $0.destination = nil
        }
        await closeStore.finish()
    }

    @Test("画像のアップロード中は保存を拒否し、保存中の連打を無視する")
    @MainActor
    func rejectsIncompleteImageAndDuplicateSave() async {
        let original = makeStore()
        var uploadingEditor = makeImageEditor(
            store: original, draft: .uploading(Data([1]))
        )
        uploadingEditor.activeUploadID = UUID()
        var uploadingState = makeState(store: original)
        uploadingState.destination = .storeAdImage(uploadingEditor)
        let uploadingStore = makeTestStore(initial: uploadingState)
        await uploadingStore.send(.destination(.presented(.storeAdImage(.saveTapped)))) {
            $0.alert = .error("画像のアップロードが完了するまで保存できません。")
        }
        await uploadingStore.finish()

        var savingEditor = makeImageEditor(store: original)
        savingEditor.isSaving = true
        var savingState = makeState(store: original)
        savingState.destination = .storeAdImage(savingEditor)
        let savingStore = makeTestStore(initial: savingState)
        await savingStore.send(.destination(.presented(.storeAdImage(.saveTapped))))
        #expect(savingStore.state.destination?.storeAdImage?.isSaving == true)
        #expect(savingStore.state.alert == nil)
        await savingStore.finish()
    }

    @Test("画像保存中の失敗は編集画面がなければ親画面の警告に表示する")
    @MainActor
    func imageSaveFailureWithoutEditorShowsParentAlert() async {
        let error = AppError.be(.network("offline"))
        let store = makeTestStore(initial: makeState())

        await store.send(.adImagesSaveReceived(.failure(error))) {
            $0.alert = .error("画像の保存に失敗しました。\n\(error.message)")
        }
        await store.finish()
    }

    @Test("購入結果の更新残高と購入日時のある復元結果を反映する")
    @MainActor
    func purchaseAndRestoreRefreshParentCreditState() async {
        let original = makeStore()
        let catalog = Shared(value: StoreCreditProductCatalog())
        let initialCredit = StoreCreditFeature.State(
            store: original,
            balance: CreditAccount(storeId: original.id, balance: 0),
            storeCreditCatalog: catalog
        )
        var initial = makeState(store: original)
        initial.destination = .credit(initialCredit)
        let store = makeTestStore(initial: initial)
        store.exhaustivity = .off

        let purchasedBalance = CreditAccount(storeId: original.id, balance: 750)
        let purchaseResult = PurchaseResult(transactionId: "tx", creditedAmount: 500, balance: 750)
        var purchasedCredit = initialCredit
        purchasedCredit.balance = purchasedBalance
        purchasedCredit.alert = AlertFeature.success("500ptを追加しました。")
        await store.send(
            .destination(
                .presented(
                    .credit(
                        .purchaseReceived(
                            .success(
                                StoreCreditPurchaseCompletion(
                                    result: .completed(purchaseResult), balance: purchasedBalance)
                            )))))
        ) {
            $0.balance = purchasedBalance
            $0.hasPurchasedCredits = true
            $0.destination = .credit(purchasedCredit)
        }

        let lastPurchasedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let restoredBalance = CreditAccount(
            storeId: original.id, balance: 750, lastPurchasedAt: lastPurchasedAt
        )
        var restoredCredit = initialCredit
        restoredCredit.balance = restoredBalance
        restoredCredit.hasLoadedHistory = true
        restoredCredit.alert = AlertFeature.success("購入情報を同期しました。")
        let restoreStore = makeTestStore(
            initial: {
                var state = makeState(store: original)
                state.destination = .credit(initialCredit)
                return state
            }())
        await restoreStore.send(
            .destination(
                .presented(
                    .credit(
                        .restoreReceived(
                            .success(
                                .restored(
                                    StoreCreditRestoreCompletion(
                                        balance: restoredBalance, history: [], refreshErrorMessage: nil)
                                ))))))
        ) {
            $0.balance = restoredBalance
            $0.hasPurchasedCredits = true
            $0.destination = .credit(restoredCredit)
        }
        #expect(restoreStore.state.hasPurchasedCredits == true)
        await store.finish()
        await restoreStore.finish()
    }

    @Test("子画面のdismissとAlertの確認・閉じる操作を親状態へ反映する")
    @MainActor
    func dismissesDestinationAndAlerts() async {
        let original = makeStore()
        let child = StoreCreditFeature.State(
            store: original,
            balance: CreditAccount(storeId: original.id, balance: 0),
            storeCreditCatalog: Shared(value: StoreCreditProductCatalog())
        )
        var initial = makeState(store: original)
        initial.destination = .credit(child)
        let destinationStore = makeTestStore(initial: initial)
        await destinationStore.send(.destination(.dismiss)) { $0.destination = nil }

        var alertState = makeState(store: original)
        alertState.alert = .success("保存しました")
        let okStore = makeTestStore(initial: alertState)
        await okStore.send(.alert(.presented(.okTapped))) { $0.alert = nil }

        var dismissState = makeState(store: original)
        dismissState.alert = .error("通信エラー")
        let alertDismissStore = makeTestStore(initial: dismissState)
        await alertDismissStore.send(.alert(.dismiss)) { $0.alert = nil }

        await destinationStore.finish()
        await okStore.finish()
        await alertDismissStore.finish()
    }

    @Test("購入と復元結果の残高・購入済み状態を更新する")
    @MainActor
    func purchaseAndRestoreUpdateCreditState() async {
        let original = makeStore()
        var state = makeState(store: original)
        let initialCredit = StoreCreditFeature.State(
            store: original,
            balance: CreditAccount(storeId: original.id, balance: 0),
            storeCreditCatalog: Shared(value: StoreCreditProductCatalog())
        )
        state.destination = .credit(initialCredit)
        let store = makeTestStore(initial: state)
        let result = PurchaseResult(transactionId: "tx", creditedAmount: 500, balance: 500)
        let purchaseAction: StoreDashboardFeature.Action = .destination(
            .presented(
                .credit(
                    .purchaseReceived(
                        .success(
                            StoreCreditPurchaseCompletion(result: .completed(result))
                        ))))
        )
        var purchasedCredit = initialCredit
        purchasedCredit.alert = AlertFeature.success("500ptを追加しました。")
        await store.send(purchaseAction) {
            $0.balance = CreditAccount(storeId: original.id, balance: 500)
            $0.hasPurchasedCredits = true
            $0.destination = .credit(purchasedCredit)
        }
        let restoredBalance = CreditAccount(storeId: original.id, balance: 750)
        let history = [
            PurchaseHistoryItem(
                transactionId: "restored", productId: "credit-500", creditedAmount: 500,
                purchasedAt: Date(timeIntervalSince1970: 1)
            )
        ]
        let restoredAction: StoreDashboardFeature.Action = .destination(
            .presented(
                .credit(
                    .restoreReceived(
                        .success(
                            .restored(
                                StoreCreditRestoreCompletion(
                                    balance: restoredBalance, history: history, refreshErrorMessage: nil)
                            )))))
        )
        var restoredCredit = purchasedCredit
        restoredCredit.balance = restoredBalance
        restoredCredit.purchaseHistory = history
        restoredCredit.hasLoadedHistory = true
        restoredCredit.alert = AlertFeature.success("購入情報を同期しました。")
        await store.send(restoredAction) {
            $0.balance = restoredBalance
            $0.hasPurchasedCredits = true
            $0.destination = .credit(restoredCredit)
        }
        var emptyHistoryCredit = restoredCredit
        emptyHistoryCredit.purchaseHistory = []
        await store.send(
            .destination(
                .presented(
                    .credit(
                        .restoreReceived(
                            .success(
                                .restored(
                                    StoreCreditRestoreCompletion(balance: nil, history: [], refreshErrorMessage: nil)
                                ))))))
        ) {
            $0.destination = .credit(emptyHistoryCredit)
        }
        #expect(store.state.hasPurchasedCredits == true)
        await store.finish()
    }

    private func makeState(store: AdvertiserStore? = nil) -> StoreDashboardFeature.State {
        StoreDashboardFeature.State(store: store ?? makeStore(), festivals: [festival()])
    }

    private func makeImageEditor(
        store: AdvertiserStore,
        draft: ImageEditFeature.Draft = .unchanged
    ) -> ImageEditFeature.State {
        var editor = ImageEditFeature.State(
            targetType: .store,
            targetID: store.id,
            image: ImagePath(light: store.bannerImagePath, dark: store.interstitialImagePath),
            selectedMode: .banner
        )
        editor.drafts[.banner] = draft
        return editor
    }

    private func makeTestStore(
        initial: StoreDashboardFeature.State,
        credit: StoreCreditUsecaseSpy? = nil,
        dataFetcher: StoreDataFetcherSpy? = nil
    ) -> TestStore<StoreDashboardFeature.State, StoreDashboardFeature.Action> {
        let creditUsecase = credit ?? StoreCreditUsecaseSpy()
        let storeFetcher = dataFetcher ?? StoreDataFetcherSpy(stores: [], response: makeStore())
        return TestStore(initialState: initial) {
            StoreDashboardFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0[StoreCreditUsecaseKey.self] = creditUsecase
            $0.advertiserStoreUsecase = AdvertiserStoreUsecase()
            $0[StoreDataFetcherKey.self] = storeFetcher
        }
    }

    private func festival() -> Festival {
        Festival(id: "festival", name: "Festival", subname: "Festival", base: Coordinate(latitude: 35, longitude: 139))
    }

    private func makeStore(id: String = "store", name: String = "Shop") -> AdvertiserStore {
        AdvertiserStore(
            id: id, festivalId: "festival", ownerId: "owner",
            purchaseAccountToken: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: name, businessHours: "10:00-18:00"
        )
    }
}
