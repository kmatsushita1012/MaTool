import Dependencies
import Shared

extension DependencyValues {
    var storeCreditUsecase: any StoreCreditUsecaseProtocol {
        get { self[StoreCreditUsecaseKey.self] }
        set { self[StoreCreditUsecaseKey.self] = newValue }
    }
}

enum StoreCreditPurchaseResult: Equatable, Sendable {
    case completed(PurchaseResult)
    case pending
    case cancelled
}

struct StoreCreditProduct: Equatable, Sendable, Identifiable {
    let id: String
    let displayName: String
    let description: String
    let displayPrice: String
}

struct StoreCreditProductCatalog: Equatable, Sendable {
    var products: [StoreCreditProduct] = []
    var errorMessage: String?
    var isLoading = false
    var hasAttemptedLoad = false
}

protocol StoreCreditUsecaseProtocol: Sendable {
    func loadProducts() async throws -> [StoreCreditProduct]
    func loadBalance(storeId: Store.ID) async throws -> CreditAccount
    func loadHistory(storeId: Store.ID) async throws -> [PurchaseHistoryItem]
    func purchase(store: Store, productId: String) async throws -> StoreCreditPurchaseResult
    func restorePurchases(for store: Store) async throws -> Bool
    func recoverUnfinishedPurchases(for stores: [Store]) async
}

struct StoreCreditUsecase: StoreCreditUsecaseProtocol {
    @Dependency(CreditDataFetcherKey.self) private var dataFetcher
    @Dependency(\.storeKitClient) private var storeKitClient
    @Dependency(\.values) private var values

    func loadProducts() async throws -> [StoreCreditProduct] {
        try await storeKitClient.products().map {
            StoreCreditProduct(
                id: $0.id,
                displayName: $0.displayName,
                description: $0.description,
                displayPrice: $0.displayPrice
            )
        }
    }

    func loadBalance(storeId: Store.ID) async throws -> CreditAccount {
        try await dataFetcher.fetchBalance(storeId: storeId)
    }

    func loadHistory(storeId: Store.ID) async throws -> [PurchaseHistoryItem] {
        try await dataFetcher.fetchHistory(storeId: storeId)
    }

    func purchase(store: Store, productId: String) async throws -> StoreCreditPurchaseResult {
        switch try await storeKitClient.purchase(productId: productId, appAccountToken: store.purchaseAccountToken) {
        case .cancelled:
            return .cancelled
        case .pending:
            return .pending
        case .purchased(let transaction):
            let result = try await dataFetcher.claim(
                storeId: store.id,
                signedTransactionInfo: transaction.signedTransactionInfo
            )
            await storeKitClient.finish(transactionId: transaction.transactionId)
            return .completed(result)
        }
    }

    func restorePurchases(for store: Store) async throws -> Bool {
        guard try await storeKitClient.synchronizePurchases() else { return false }
        await recoverUnfinishedStoreCreditPurchases(
            for: [store],
            storeKitClient: storeKitClient,
            creditDataFetcher: dataFetcher,
            legacyProductIDs: legacyProductIDs
        )
        return true
    }

    func recoverUnfinishedPurchases(for stores: [Store]) async {
        await recoverUnfinishedStoreCreditPurchases(
            for: stores,
            storeKitClient: storeKitClient,
            creditDataFetcher: dataFetcher,
            legacyProductIDs: legacyProductIDs
        )
    }

    private var legacyProductIDs: Set<String> {
        Set([values.storeCreditProductId500, values.storeCreditProductId1000].compactMap { $0 })
    }
}

enum StoreCreditUsecaseKey: DependencyKey {
    static let liveValue: any StoreCreditUsecaseProtocol = StoreCreditUsecase()
}
