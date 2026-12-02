import Foundation
import Shared
@testable import iOSApp

actor AdvertiserAuthUsecaseSpy: AdvertiserAuthUsecaseProtocol {
    enum Call: Equatable, Sendable {
        case signUp(String, String)
        case confirmSignUp(String, String, String)
        case signIn(String, String)
    }

    private let signUpResult: Result<AdvertiserSignUpResult, AppError>
    private let confirmResult: Result<UserRole, AppError>
    private let signInResult: Result<UserRole, AppError>
    private(set) var recorded: [Call] = []

    init(
        signUpResult: Result<AdvertiserSignUpResult, AppError> = .success(.confirmationRequired),
        confirmResult: Result<UserRole, AppError> = .success(.advertiser("owner")),
        signInResult: Result<UserRole, AppError> = .success(.advertiser("owner"))
    ) {
        self.signUpResult = signUpResult
        self.confirmResult = confirmResult
        self.signInResult = signInResult
    }

    func calls() -> [Call] { recorded }

    func signUp(email: String, password: String) async throws -> AdvertiserSignUpResult {
        recorded.append(.signUp(email, password))
        return try signUpResult.get()
    }

    func confirmSignUp(email: String, password: String, code: String) async throws -> UserRole {
        recorded.append(.confirmSignUp(email, password, code))
        return try confirmResult.get()
    }

    func signIn(email: String, password: String) async throws -> UserRole {
        recorded.append(.signIn(email, password))
        return try signInResult.get()
    }
}

actor AdvertiserDashboardUsecaseSpy: AdvertiserDashboardUsecaseProtocol {
    private let preparation: AdvertiserDashboardPreparation
    private(set) var callCount = 0

    init(preparation: AdvertiserDashboardPreparation) {
        self.preparation = preparation
    }

    func callAsFunction() async -> AdvertiserDashboardPreparation {
        callCount += 1
        return preparation
    }
}

actor AdvertiserAuthDataFetcherSpy: AdvertiserAuthDataFetcherProtocol {
    enum Call: Equatable, Sendable {
        case signUp(email: String, password: String)
        case confirm(email: String, code: String)
    }

    private let failure: AppError?
    private(set) var recorded: [Call] = []

    init(failure: AppError? = nil) { self.failure = failure }

    func calls() -> [Call] { recorded }

    func signUp(email: String, password: String) async throws {
        recorded.append(.signUp(email: email, password: password))
        if let failure { throw failure }
    }

    func confirmSignUp(email: String, code: String) async throws {
        recorded.append(.confirm(email: email, code: code))
        if let failure { throw failure }
    }
}

actor AdvertiserAuthProviderSpy {
    private let signInResponse: SignInResponse
    private let roleResult: Result<UserRole, AppError>
    private(set) var signInRequests: [(String, String)] = []
    private(set) var signOutCalls = 0
    private(set) var roleCalls = 0

    init(
        signInResponse: SignInResponse = .success,
        roleResult: Result<UserRole, AppError> = .success(.advertiser("owner"))
    ) {
        self.signInResponse = signInResponse
        self.roleResult = roleResult
    }

    nonisolated var client: AuthProvider {
        AuthProvider(
            initialize: { throw SpyInvocationError.unexpected("AuthProvider.initialize") },
            signIn: { username, password in
                await self.recordSignIn(username, password)
                return await self.signInResponseValue()
            },
            confirmSignIn: { _ in throw SpyInvocationError.unexpected("AuthProvider.confirmSignIn") },
            getUserRole: {
                await self.recordRoleLookup()
                return try await self.roleValue().get()
            },
            getTokens: { throw SpyInvocationError.unexpected("AuthProvider.getTokens") },
            signOut: { await self.recordSignOut() },
            changePassword: { _, _ in throw SpyInvocationError.unexpected("AuthProvider.changePassword") },
            resetPassword: { _ in throw SpyInvocationError.unexpected("AuthProvider.resetPassword") },
            confirmResetPassword: { _, _, _ in throw SpyInvocationError.unexpected("AuthProvider.confirmResetPassword") },
            updateEmail: { _ in throw SpyInvocationError.unexpected("AuthProvider.updateEmail") },
            confirmUpdateEmail: { _ in throw SpyInvocationError.unexpected("AuthProvider.confirmUpdateEmail") }
        )
    }

    func signInCalls() -> [(String, String)] { signInRequests }
    func signOutCallCount() -> Int { signOutCalls }
    func roleCallCount() -> Int { roleCalls }

    private func recordSignIn(_ email: String, _ password: String) {
        signInRequests.append((email, password))
    }

    private func signInResponseValue() -> SignInResponse { signInResponse }
    private func roleValue() -> Result<UserRole, AppError> { roleResult }
    private func recordRoleLookup() { roleCalls += 1 }
    private func recordSignOut() { signOutCalls += 1 }
}

actor StoreDataFetcherSpy: StoreDataFetcherProtocol {
    enum Call: Equatable, Sendable {
        case fetchOwnedStores
        case create(festivalId: Festival.ID, name: String, address: String?, coordinate: Coordinate?, businessHours: String, description: String?)
        case update(Store.ID)
    }

    private let stores: [Store]
    private let response: Store
    private let failure: AppError?
    private(set) var recorded: [Call] = []

    init(stores: [Store] = [], response: Store, failure: AppError? = nil) {
        self.stores = stores
        self.response = response
        self.failure = failure
    }

    func calls() -> [Call] { recorded }

    func fetchOwnedStores() async throws -> [Store] {
        recorded.append(.fetchOwnedStores)
        if let failure { throw failure }
        return stores
    }

    func create(festivalId: Festival.ID, request: StoreCreateRequest) async throws -> Store {
        recorded.append(.create(
            festivalId: festivalId,
            name: request.name,
            address: request.address,
            coordinate: request.coordinate,
            businessHours: request.businessHours,
            description: request.description
        ))
        if let failure { throw failure }
        return response
    }

    func update(_ store: Store) async throws -> Store {
        recorded.append(.update(store.id))
        if let failure { throw failure }
        return response
    }
}

actor CreditDataFetcherSpy: CreditDataFetcherProtocol {
    enum Call: Equatable, Sendable {
        case balance(Store.ID)
        case history(Store.ID)
        case claim(Store.ID, String)
    }

    private let balance: CreditAccount
    private let history: [PurchaseHistoryItem]
    private let purchase: PurchaseResult
    private let failure: AppError?
    private(set) var recorded: [Call] = []

    init(
        balance: CreditAccount,
        history: [PurchaseHistoryItem] = [],
        purchase: PurchaseResult = PurchaseResult(transactionId: "transaction", creditedAmount: 500, balance: 500),
        failure: AppError? = nil
    ) {
        self.balance = balance
        self.history = history
        self.purchase = purchase
        self.failure = failure
    }

    func calls() -> [Call] { recorded }

    func fetchBalance(storeId: Store.ID) async throws -> CreditAccount {
        recorded.append(.balance(storeId))
        if let failure { throw failure }
        return balance
    }

    func fetchHistory(storeId: Store.ID) async throws -> [PurchaseHistoryItem] {
        recorded.append(.history(storeId))
        if let failure { throw failure }
        return history
    }

    func claim(storeId: Store.ID, signedTransactionInfo: String) async throws -> PurchaseResult {
        recorded.append(.claim(storeId, signedTransactionInfo))
        if let failure { throw failure }
        return purchase
    }
}

actor StoreKitClientSpy: StoreKitClientProtocol {
    private let productList: [StoreCreditProduct]
    private let sponsorshipProductList: [StoreKitSponsorshipProduct]
    private let purchaseOutcome: StoreKitPurchaseOutcome
    private let purchaseOutcomeProvider: (@Sendable (String, UUID) -> StoreKitPurchaseOutcome)?
    private let shouldSynchronize: Bool
    private var transactions: [StoreKitTransactionInfo]
    private let allTransactionHistory: [StoreKitTransactionInfo]?
    private(set) var purchases: [(String, UUID)] = []
    private(set) var synchronizationCalls = 0
    private(set) var transactionUpdateStreamRequests = 0
    private(set) var finishedTransactionIDs: [String] = []

    init(
        products: [StoreCreditProduct] = [],
        sponsorshipProducts: [StoreKitSponsorshipProduct] = [],
        purchaseOutcome: StoreKitPurchaseOutcome = .cancelled,
        purchaseOutcomeProvider: (@Sendable (String, UUID) -> StoreKitPurchaseOutcome)? = nil,
        shouldSynchronize: Bool = true,
        transactions: [StoreKitTransactionInfo] = [],
        allTransactionHistory: [StoreKitTransactionInfo]? = nil
    ) {
        productList = products
        sponsorshipProductList = sponsorshipProducts
        self.purchaseOutcome = purchaseOutcome
        self.purchaseOutcomeProvider = purchaseOutcomeProvider
        self.shouldSynchronize = shouldSynchronize
        self.transactions = transactions
        self.allTransactionHistory = allTransactionHistory
    }

    func products() async throws -> [StoreCreditProduct] { productList }
    func sponsorshipProducts() async throws -> [StoreKitSponsorshipProduct] { sponsorshipProductList }

    func purchase(productId: String, appAccountToken: UUID) async throws -> StoreKitPurchaseOutcome {
        purchases.append((productId, appAccountToken))
        let outcome = purchaseOutcomeProvider?(productId, appAccountToken) ?? purchaseOutcome
        if case .purchased(let transaction) = outcome,
           !transactions.contains(where: { $0.transactionId == transaction.transactionId }) {
            transactions.append(transaction)
        }
        return outcome
    }

    func synchronizePurchases() async throws -> Bool {
        synchronizationCalls += 1
        return shouldSynchronize
    }

    func unfinishedTransactions() async -> [StoreKitTransactionInfo] { transactions }
    func allTransactions() async -> [StoreKitTransactionInfo] { allTransactionHistory ?? transactions }
    func transactionUpdates() async -> AsyncStream<StoreKitTransactionInfo> {
        transactionUpdateStreamRequests += 1
        let transactionList = transactions
        return AsyncStream { continuation in
            transactionList.forEach { continuation.yield($0) }
            continuation.finish()
        }
    }

    func finish(transactionId: String) async {
        finishedTransactionIDs.append(transactionId)
        transactions.removeAll { $0.transactionId == transactionId }
    }
}
