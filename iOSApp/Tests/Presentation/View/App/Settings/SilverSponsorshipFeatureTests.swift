import ComposableArchitecture
import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct SilverSponsorshipFeatureTests {
    @Test("年度・商品・掲載名・資格確認が揃うまで購入できない")
    func purchaseRequiresEditionProductNameAndConfirmedEntitlement() {
        var state = makeState()
        #expect(!state.canPurchase)

        state.name = "  応援者  "
        #expect(state.canPurchase)

        var unconfirmedState = makeState(confirmedPlan: nil, confirmEntitlement: false)
        unconfirmedState.name = "応援者"
        #expect(!unconfirmedState.canPurchase)

        var missingEditionState = makeState(hasEdition: false)
        missingEditionState.name = "応援者"
        #expect(!missingEditionState.canPurchase)

        var missingProductState = makeState(products: [])
        missingProductState.name = "応援者"
        #expect(!missingProductState.canPurchase)

        var existingEntitlementState = makeState(confirmedPlan: .silver)
        existingEntitlementState.name = "応援者"
        #expect(!existingEntitlementState.canPurchase)
    }

    @Test("当年度購入は現在の祭典とトリム済み掲載名でSilver single商品を使う")
    @MainActor
    func purchasesCurrentFestivalSilverSingle() async {
        let spy = SponsorshipUsecaseSpy(purchaseOutcome: .pending)
        var state = makeState()
        state.name = "  テスト応援者 \n"
        let store = TestStore(initialState: state) {
            SilverSponsorshipFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.sponsorshipUsecase = spy
        }
        store.exhaustivity = .off

        await store.send(.purchaseTapped) {
            $0.isPurchasing = true
            $0.statusMessage = nil
        }
        await store.receive(.purchaseReceived(.success(.pending))) {
            $0.isPurchasing = false
            $0.statusMessage = "購入の承認待ちです。確定後に「購入を復元」から確認できます。"
        }

        #expect(await spy.calls() == [.purchase("festival", .silverSingle, "テスト応援者", .guest)])
        await store.finish()
    }

    @Test("商品方式を年額に切り替えるとSilver annual商品を使う")
    @MainActor
    func purchasesSelectedSilverAnnualProduct() async {
        let spy = SponsorshipUsecaseSpy(purchaseOutcome: .cancelled)
        var state = makeState()
        state.name = "応援者"
        state.purchaseMode = .annual
        let store = TestStore(initialState: state) {
            SilverSponsorshipFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.sponsorshipUsecase = spy
        }
        store.exhaustivity = .off

        await store.send(.purchaseTapped) {
            $0.isPurchasing = true
            $0.statusMessage = nil
        }
        await store.receive(.purchaseReceived(.success(.cancelled))) {
            $0.isPurchasing = false
            $0.statusMessage = "購入をキャンセルしました。"
        }

        #expect(await spy.calls() == [.purchase("festival", .silverAnnual, "応援者", .guest)])
        await store.finish()
    }

    @Test("未紐付けの初回購入は掲載名の再入力後に現在の祭典へ復元する")
    @MainActor
    func restoresUnlinkedFirstPurchaseAfterInput() async {
        let spy = SponsorshipUsecaseSpy(
            recoveryOutcome: .completed(
                PurchaseResult(
                    transactionId: "transaction",
                    sponsorship: Sponsorship(
                        id: "sponsorship",
                        editionId: "edition",
                        name: "応援者",
                        plan: .silver,
                        grantedAt: Date(timeIntervalSince1970: 0)
                    )
                )
            ),
            restoreOutcome: .restored([
                .requiresInput(transactionId: "transaction", productId: .silverSingle)
            ])
        )
        let store = TestStore(initialState: makeState()) {
            SilverSponsorshipFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.sponsorshipUsecase = spy
        }
        store.exhaustivity = .off

        await store.send(.restoreTapped) {
            $0.isRestoring = true
            $0.statusMessage = nil
        }
        await store.receive(
            .restoreReceived(
                .success(
                    .restored([
                        .requiresInput(transactionId: "transaction", productId: .silverSingle)
                    ])))
        ) {
            $0.isRestoring = false
            $0.pendingRecoveries = [
                PendingSilverSponsorshipRecovery(transactionId: "transaction", productId: .silverSingle)
            ]
            $0.statusMessage = "未登録の購入が見つかりました。祭典と掲載名を確認して復元してください。"
        }
        #expect(!store.state.canRecover(transactionId: "transaction"))

        await store.send(.binding(.set(\.name, "  応援者  "))) {
            $0.name = "  応援者  "
            $0.statusMessage = nil
        }
        #expect(store.state.canRecover(transactionId: "transaction"))

        await store.send(.recoverTapped("transaction")) {
            $0.recoveringTransactionId = "transaction"
            $0.statusMessage = nil
        }
        await store.receive(
            .recoverReceived(
                .success(
                    .completed(
                        PurchaseResult(
                            transactionId: "transaction",
                            sponsorship: Sponsorship(
                                id: "sponsorship",
                                editionId: "edition",
                                name: "応援者",
                                plan: .silver,
                                grantedAt: Date(timeIntervalSince1970: 0)
                            )
                        )
                    )))
        ) {
            $0.recoveringTransactionId = nil
            $0.statusMessage = "Silver協賛の購入が完了しました。"
            $0.pendingRecoveries = []
        }

        #expect(
            await spy.calls() == [
                .restore(.guest),
                .recover("transaction", "festival", "応援者", .guest)
            ])
        await store.finish()
    }
}

private func makeState(
    hasEdition: Bool = true,
    confirmedPlan: SponsorshipPlan? = nil,
    confirmEntitlement: Bool = true,
    products: [SponsorshipProduct] = silverProducts
) -> SilverSponsorshipFeature.State {
    var appState = AppStateFixture.state(hasEdition: hasEdition)
    if confirmEntitlement, let context = appState.sponsorshipEntitlementContext(for: .guest) {
        appState.festivalState.sponsorshipEntitlement = SponsorshipEntitlement(
            context: context,
            plan: confirmedPlan
        )
    }
    return SilverSponsorshipFeature.State(
        appState: Shared(value: appState),
        productCatalog: Shared(
            value: SponsorshipProductCatalog(
                products: products,
                hasAttemptedLoad: true
            )
        )
    )
}

private let silverProducts = [
    SponsorshipProduct(
        id: .silverSingle,
        plan: .silver,
        mode: .single,
        displayName: "Silver 当年度",
        displayPrice: "¥500"
    ),
    SponsorshipProduct(
        id: .silverAnnual,
        plan: .silver,
        mode: .annual,
        displayName: "Silver 年額",
        displayPrice: "¥500/年"
    )
]
