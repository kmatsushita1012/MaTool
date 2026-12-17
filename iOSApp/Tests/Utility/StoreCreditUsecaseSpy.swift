import Shared
import Testing
@testable import iOSApp

actor StoreCreditUsecaseSpy: StoreCreditUsecaseProtocol {
    enum Call: Equatable, Sendable {
        case products
        case balance(Store.ID)
        case history(Store.ID)
        case purchase(Store.ID, String)
        case restore(Store.ID)
    }

    private let products: [StoreCreditProduct]
    private let productFailure: AppError?
    private let balance: CreditAccount?
    private let balanceFailure: AppError?
    private let history: [PurchaseHistoryItem]?
    private let historyFailure: AppError?
    private let purchaseResult: StoreCreditPurchaseResult?
    private let shouldRestore: Bool?
    private(set) var productLoadCount = 0
    private(set) var recorded: [Call] = []

    init(
        products: [StoreCreditProduct] = [],
        productFailure: AppError? = nil,
        balance: CreditAccount? = nil,
        balanceFailure: AppError? = nil,
        history: [PurchaseHistoryItem]? = nil,
        historyFailure: AppError? = nil,
        purchaseResult: StoreCreditPurchaseResult? = nil,
        shouldRestore: Bool? = nil
    ) {
        self.products = products
        self.productFailure = productFailure
        self.balance = balance
        self.balanceFailure = balanceFailure
        self.history = history
        self.historyFailure = historyFailure
        self.purchaseResult = purchaseResult
        self.shouldRestore = shouldRestore
    }

    func calls() -> [Call] { recorded }

    func loadProducts() async throws -> [StoreCreditProduct] {
        productLoadCount += 1
        recorded.append(.products)
        if let productFailure { throw productFailure }
        return products
    }

    func loadBalance(storeId: Store.ID) async throws -> CreditAccount {
        recorded.append(.balance(storeId))
        if let balanceFailure { throw balanceFailure }
        guard let balance else { throw SpyInvocationError.unexpected("StoreCreditUsecase.loadBalance") }
        return balance
    }

    func loadHistory(storeId: Store.ID) async throws -> [PurchaseHistoryItem] {
        recorded.append(.history(storeId))
        if let historyFailure { throw historyFailure }
        guard let history else { throw SpyInvocationError.unexpected("StoreCreditUsecase.loadHistory") }
        return history
    }

    func purchase(store: Store, productId: String) async throws -> StoreCreditPurchaseResult {
        recorded.append(.purchase(store.id, productId))
        guard let purchaseResult else { throw SpyInvocationError.unexpected("StoreCreditUsecase.purchase") }
        return purchaseResult
    }

    func restorePurchases(for store: Store) async throws -> Bool {
        recorded.append(.restore(store.id))
        guard let shouldRestore else { throw SpyInvocationError.unexpected("StoreCreditUsecase.restorePurchases") }
        return shouldRestore
    }

    func recoverUnfinishedPurchases(for stores: [Store]) async {
        Issue.record("Unexpected StoreCreditUsecase.recoverUnfinishedPurchases call")
    }
}
