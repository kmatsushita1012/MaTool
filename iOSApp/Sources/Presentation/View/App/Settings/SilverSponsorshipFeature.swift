import ComposableArchitecture
import Foundation
import Shared

struct PendingSilverSponsorshipRecovery: Equatable, Identifiable, Sendable {
    let transactionId: String
    let productId: SponsorshipProductID

    var id: String { transactionId }
}

@Reducer
struct SilverSponsorshipFeature {
    @ObservableState
    struct State: Equatable {
        @Shared var appState: AppState?
        @Shared var productCatalog: SponsorshipProductCatalog

        var name = ""
        var purchaseMode: SponsorshipPurchaseMode = .single
        var isPurchasing = false
        var isRestoring = false
        var recoveringTransactionId: String?
        var pendingRecoveries: [PendingSilverSponsorshipRecovery] = []
        var statusMessage: String?

        var festivalId: Festival.ID? { appState?.festivalState.festival.id }
        var festivalName: String? { appState?.festivalState.festival.name }
        var editionYear: Int? { appState?.festivalState.edition?.year }
        var selectedProduct: SponsorshipProduct? {
            productCatalog.product(plan: .silver, mode: purchaseMode)
        }
        var isEntitlementConfirmed: Bool {
            guard let appState,
                let context = appState.sponsorshipEntitlementContext(for: .guest)
            else { return false }
            return appState.festivalState.sponsorshipEntitlement?.context == context
        }
        var confirmedPlan: SponsorshipPlan? {
            guard isEntitlementConfirmed else { return nil }
            return appState?.festivalState.sponsorshipEntitlement?.plan
        }
        var hasActiveEntitlement: Bool { confirmedPlan != nil }
        var isBusy: Bool { isPurchasing || isRestoring || recoveringTransactionId != nil }
        var canRetryEntitlement: Bool {
            appState?.sponsorshipEntitlementContext(for: .guest) != nil && !isBusy
        }
        var canPurchase: Bool {
            festivalId != nil
                && editionYear != nil
                && selectedProduct != nil
                && productCatalog.hasAttemptedLoad
                && !productCatalog.isLoading
                && productCatalog.errorMessage == nil
                && isEntitlementConfirmed
                && !hasActiveEntitlement
                && name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                && pendingRecoveries.isEmpty
                && !isBusy
        }

        func canRecover(transactionId: String) -> Bool {
            guard let pending = pendingRecoveries.first(where: { $0.transactionId == transactionId }) else {
                return false
            }
            return pending.productId.plan == .silver
                && festivalId != nil
                && editionYear != nil
                && isEntitlementConfirmed
                && !hasActiveEntitlement
                && name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                && !isBusy
        }

        init(
            appState: Shared<AppState?>,
            productCatalog: Shared<SponsorshipProductCatalog>
        ) {
            self._appState = appState
            self._productCatalog = productCatalog
        }
    }

    @CasePathable
    enum Action: Equatable, BindableAction {
        case binding(BindingAction<State>)
        case appeared
        case retryProductsTapped
        case productsReceived(AppResult<[SponsorshipProduct]>)
        case entitlementRetryTapped
        case purchaseTapped
        case purchaseReceived(AppResult<SponsorshipPurchaseOutcome>)
        case restoreTapped
        case restoreReceived(AppResult<SponsorshipRestoreOutcome>)
        case recoverTapped(String)
        case recoverReceived(AppResult<SponsorshipPurchaseOutcome>)
    }

    @Dependency(\.sponsorshipUsecase) private var sponsorshipUsecase

    var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                state.statusMessage = nil
                return .none

            case .appeared:
                guard !state.productCatalog.hasAttemptedLoad else { return .none }
                return loadProducts(state: &state)

            case .retryProductsTapped:
                guard !state.productCatalog.isLoading else { return .none }
                return loadProducts(state: &state)

            case .productsReceived(.success(let products)):
                state.$productCatalog.withLock {
                    $0.products = products
                    $0.errorMessage = nil
                    $0.isLoading = false
                    $0.hasAttemptedLoad = true
                }
                return .none

            case .productsReceived(.failure(let error)):
                state.$productCatalog.withLock {
                    $0.errorMessage = error.message
                    $0.isLoading = false
                    $0.hasAttemptedLoad = true
                }
                return .none

            case .entitlementRetryTapped:
                guard state.canRetryEntitlement else { return .none }
                return .none

            case .purchaseTapped:
                guard state.canPurchase,
                    let festivalId = state.festivalId,
                    let product = state.selectedProduct
                else { return .none }
                state.isPurchasing = true
                state.statusMessage = nil
                let name = state.name.trimmingCharacters(in: .whitespacesAndNewlines)
                return .task(Action.purchaseReceived) {
                    try await sponsorshipUsecase.purchase(
                        festivalId: festivalId,
                        productId: product.id,
                        name: name,
                        userRole: .guest
                    )
                }

            case .purchaseReceived(.failure(let error)):
                state.isPurchasing = false
                state.statusMessage = "購入を完了できませんでした。\(error.message)"
                return .none

            case .purchaseReceived(.success(let outcome)):
                state.isPurchasing = false
                apply(outcome, to: &state)
                return .none

            case .restoreTapped:
                guard !state.isBusy else { return .none }
                state.isRestoring = true
                state.statusMessage = nil
                return .task(Action.restoreReceived) {
                    try await sponsorshipUsecase.restorePurchases(userRole: .guest)
                }

            case .restoreReceived(.failure(let error)):
                state.isRestoring = false
                state.statusMessage = "購入を復元できませんでした。\(error.message)"
                return .none

            case .restoreReceived(.success(.cancelled)):
                state.isRestoring = false
                state.statusMessage = "購入の復元をキャンセルしました。"
                return .none

            case .restoreReceived(.success(.restored(let results))):
                state.isRestoring = false
                state.pendingRecoveries = results.compactMap { result in
                    guard case .requiresInput(let transactionId, let productId) = result,
                        productId.plan == .silver
                    else { return nil }
                    return PendingSilverSponsorshipRecovery(
                        transactionId: transactionId,
                        productId: productId
                    )
                }
                let restoredCount = results.filter(isResolved).count
                if !state.pendingRecoveries.isEmpty {
                    state.statusMessage = "未登録の購入が見つかりました。祭典と掲載名を確認して復元してください。"
                } else if let error = results.compactMap(failureMessage).first {
                    state.statusMessage = "一部の購入を確認できませんでした。\(error)"
                } else if restoredCount > 0 {
                    state.statusMessage = "購入を復元しました。"
                } else {
                    state.statusMessage = "復元できる協賛購入はありませんでした。"
                }
                return .none

            case .recoverTapped(let transactionId):
                guard state.canRecover(transactionId: transactionId),
                    let festivalId = state.festivalId
                else { return .none }
                state.recoveringTransactionId = transactionId
                state.statusMessage = nil
                let name = state.name.trimmingCharacters(in: .whitespacesAndNewlines)
                return .task(Action.recoverReceived) {
                    try await sponsorshipUsecase.recoverPurchase(
                        transactionId: transactionId,
                        festivalId: festivalId,
                        name: name,
                        userRole: .guest
                    )
                }

            case .recoverReceived(.failure(let error)):
                state.recoveringTransactionId = nil
                state.statusMessage = "購入を復元できませんでした。\(error.message)"
                return .none

            case .recoverReceived(.success(let outcome)):
                let transactionId = state.recoveringTransactionId
                state.recoveringTransactionId = nil
                apply(outcome, to: &state)
                if case .completed = outcome, let transactionId {
                    state.pendingRecoveries.removeAll { $0.transactionId == transactionId }
                } else if case .alreadyClaimed = outcome, let transactionId {
                    state.pendingRecoveries.removeAll { $0.transactionId == transactionId }
                } else if case .revoked = outcome, let transactionId {
                    state.pendingRecoveries.removeAll { $0.transactionId == transactionId }
                }
                return .none
            }
        }
    }

    private func loadProducts(state: inout State) -> Effect<Action> {
        state.$productCatalog.withLock {
            $0.hasAttemptedLoad = true
            $0.isLoading = true
            $0.errorMessage = nil
            $0.products = []
        }
        return .task(Action.productsReceived) {
            try await sponsorshipUsecase.loadProducts()
        }
    }
}

private func apply(_ outcome: SponsorshipPurchaseOutcome, to state: inout SilverSponsorshipFeature.State) {
    switch outcome {
    case .completed:
        state.statusMessage = "Silver協賛の購入が完了しました。"
    case .alreadyClaimed:
        state.statusMessage = "この購入はすでに確認済みです。"
    case .pending:
        state.statusMessage = "購入の承認待ちです。確定後に「購入を復元」から確認できます。"
    case .cancelled:
        state.statusMessage = "購入をキャンセルしました。"
    case .recoveryRequired:
        state.statusMessage = "購入の確定を確認できません。購入を復元して再試行してください。"
    case .requiresInput(let transactionId, let productId):
        if productId.plan == .silver,
            !state.pendingRecoveries.contains(where: { $0.transactionId == transactionId })
        {
            state.pendingRecoveries.append(
                PendingSilverSponsorshipRecovery(transactionId: transactionId, productId: productId)
            )
        }
        state.statusMessage = "未登録の購入が見つかりました。祭典と掲載名を確認して復元してください。"
    case .revoked:
        state.statusMessage = "この購入は返金または取消済みです。"
    case .ignored:
        state.statusMessage = "この購入を協賛資格として確認できませんでした。"
    }
}

private func isResolved(_ result: SponsorshipTransactionRecoveryResult) -> Bool {
    switch result {
    case .claimed, .alreadyClaimed, .revoked: true
    case .requiresInput, .failed, .ignored: false
    }
}

private func failureMessage(_ result: SponsorshipTransactionRecoveryResult) -> String? {
    guard case .failed(_, let error) = result else { return nil }
    return error.message
}
