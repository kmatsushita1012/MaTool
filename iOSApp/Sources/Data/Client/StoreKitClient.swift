import Dependencies
import Foundation
import StoreKit

struct StoreCreditProduct: Equatable, Sendable, Identifiable {
    let id: String
    let displayName: String
    let description: String
    let displayPrice: String
}

struct StoreKitTransactionInfo: Equatable, Sendable {
    let transactionId: String
    let originalTransactionId: String
    let productId: String
    let signedTransactionInfo: String
    let appAccountToken: UUID?
    let expirationDate: Date?
    let revocationDate: Date?

    init(
        transactionId: String,
        signedTransactionInfo: String,
        appAccountToken: UUID?,
        originalTransactionId: String? = nil,
        productId: String = "",
        expirationDate: Date? = nil,
        revocationDate: Date? = nil
    ) {
        self.transactionId = transactionId
        self.originalTransactionId = originalTransactionId ?? transactionId
        self.productId = productId
        self.signedTransactionInfo = signedTransactionInfo
        self.appAccountToken = appAccountToken
        self.expirationDate = expirationDate
        self.revocationDate = revocationDate
    }
}

struct StoreKitSponsorshipProduct: Equatable, Sendable, Identifiable {
    enum Kind: Equatable, Sendable {
        case nonRenewingSubscription
        case autoRenewableSubscription
        case other
    }

    let id: String
    let displayName: String
    let displayPrice: String
    let kind: Kind
    let subscriptionPeriod: SubscriptionPeriod?
    let subscriptionGroupID: String?
}

struct SubscriptionPeriod: Equatable, Sendable {
    enum Unit: String, Equatable, Sendable {
        case day
        case week
        case month
        case year
    }

    let value: Int
    let unit: Unit
}

enum StoreKitPurchaseOutcome: Equatable, Sendable {
    case purchased(StoreKitTransactionInfo)
    case pending
    case cancelled
}

extension DependencyValues {
    var storeKitClient: any StoreKitClientProtocol {
        get { self[StoreKitClientKey.self] }
        set { self[StoreKitClientKey.self] = newValue }
    }
}

protocol StoreKitClientProtocol: Sendable {
    func products() async throws -> [StoreCreditProduct]
    func sponsorshipProducts() async throws -> [StoreKitSponsorshipProduct]
    func purchase(productId: String, appAccountToken: UUID) async throws -> StoreKitPurchaseOutcome
    func synchronizePurchases() async throws -> Bool
    func unfinishedTransactions() async -> [StoreKitTransactionInfo]
    func allTransactions() async -> [StoreKitTransactionInfo]
    func transactionUpdates() async -> AsyncStream<StoreKitTransactionInfo>
    func finish(transactionId: String) async
}

extension StoreKitClientProtocol {
    func sponsorshipProducts() async throws -> [StoreKitSponsorshipProduct] { [] }
    func allTransactions() async -> [StoreKitTransactionInfo] { [] }
    func transactionUpdates() async -> AsyncStream<StoreKitTransactionInfo> {
        AsyncStream { $0.finish() }
    }
}

actor StoreKitClient: StoreKitClientProtocol {
    @Dependency(\.values) private var values
    private var productsById: [String: Product] = [:]
    private var transactionsById: [String: Transaction] = [:]

    func products() async throws -> [StoreCreditProduct] {
        let configuredIds = [values.storeCreditProductId500, values.storeCreditProductId1000]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        guard !configuredIds.isEmpty else {
            throw AppError.system(.unexpected("クレジット商品の Product ID が設定されていません。"))
        }

        let products = try await Product.products(for: configuredIds)
        productsById.merge(Dictionary(uniqueKeysWithValues: products.map { ($0.id, $0) })) { _, new in new }
        let order = Dictionary(uniqueKeysWithValues: configuredIds.enumerated().map { ($1, $0) })
        return products
            .map {
                StoreCreditProduct(
                    id: $0.id,
                    displayName: $0.displayName,
                    description: $0.description,
                    displayPrice: $0.displayPrice
                )
            }
            .sorted { (order[$0.id] ?? .max) < (order[$1.id] ?? .max) }
    }

    func sponsorshipProducts() async throws -> [StoreKitSponsorshipProduct] {
        let products = try await Product.products(for: values.sponsorshipProductIDs.all)
        productsById.merge(Dictionary(uniqueKeysWithValues: products.map { ($0.id, $0) })) { _, new in new }
        return products.map { product in
            StoreKitSponsorshipProduct(
                id: product.id,
                displayName: product.displayName,
                displayPrice: product.displayPrice,
                kind: Self.kind(for: product.type),
                subscriptionPeriod: product.subscription.map {
                    SubscriptionPeriod(
                        value: $0.subscriptionPeriod.value,
                        unit: Self.subscriptionPeriodUnit(for: $0.subscriptionPeriod.unit)
                    )
                },
                subscriptionGroupID: product.subscription?.subscriptionGroupID
            )
        }
    }

    func purchase(productId: String, appAccountToken: UUID) async throws -> StoreKitPurchaseOutcome {
        guard let product = productsById[productId] else {
            throw AppError.system(.unexpected("購入できる商品が見つかりません。"))
        }

        switch try await product.purchase(options: [.appAccountToken(appAccountToken)]) {
        case .success(let verification):
            guard case .verified(let transaction) = verification else {
                throw AppError.system(.unexpected("StoreKit 取引を検証できませんでした。"))
            }
            transactionsById[String(transaction.id)] = transaction
            return .purchased(Self.info(for: transaction, signedTransactionInfo: verification.jwsRepresentation))
        case .pending:
            return .pending
        case .userCancelled:
            return .cancelled
        @unknown default:
            throw AppError.system(.unexpected("購入状態を確認できませんでした。"))
        }
    }

    func synchronizePurchases() async throws -> Bool {
        do {
            try await AppStore.sync()
            return true
        } catch is CancellationError {
            return false
        } catch let error as StoreKitError {
            if case .userCancelled = error {
                return false
            }
            throw error
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain,
               nsError.code == NSURLErrorCancelled || nsError.code == NSURLErrorUserCancelledAuthentication {
                return false
            }
            throw error
        }
    }

    func unfinishedTransactions() async -> [StoreKitTransactionInfo] {
        var result: [StoreKitTransactionInfo] = []
        for await verification in Transaction.unfinished {
            guard case .verified(let transaction) = verification else { continue }
            transactionsById[String(transaction.id)] = transaction
            result.append(Self.info(for: transaction, signedTransactionInfo: verification.jwsRepresentation))
        }
        return result
    }

    func allTransactions() async -> [StoreKitTransactionInfo] {
        var result: [StoreKitTransactionInfo] = []
        for await verification in Transaction.all {
            guard case .verified(let transaction) = verification else { continue }
            transactionsById[String(transaction.id)] = transaction
            result.append(Self.info(for: transaction, signedTransactionInfo: verification.jwsRepresentation))
        }
        return result
    }

    func transactionUpdates() async -> AsyncStream<StoreKitTransactionInfo> {
        AsyncStream { continuation in
            let task = Task { [weak self] in
                for await verification in Transaction.updates {
                    guard case .verified(let transaction) = verification else { continue }
                    guard let self else { break }
                    await self.remember(transaction)
                    continuation.yield(Self.info(for: transaction, signedTransactionInfo: verification.jwsRepresentation))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func finish(transactionId: String) async {
        guard let transaction = transactionsById.removeValue(forKey: transactionId) else { return }
        await transaction.finish()
    }

    static func info(for transaction: Transaction, signedTransactionInfo: String) -> StoreKitTransactionInfo {
        StoreKitTransactionInfo(
            transactionId: String(transaction.id),
            signedTransactionInfo: signedTransactionInfo,
            appAccountToken: transaction.appAccountToken,
            originalTransactionId: String(transaction.originalID),
            productId: transaction.productID,
            expirationDate: transaction.expirationDate,
            revocationDate: transaction.revocationDate
        )
    }

    private func remember(_ transaction: Transaction) {
        transactionsById[String(transaction.id)] = transaction
    }

    static func kind(for type: Product.ProductType) -> StoreKitSponsorshipProduct.Kind {
        switch type {
        case .nonRenewable: .nonRenewingSubscription
        case .autoRenewable: .autoRenewableSubscription
        default: .other
        }
    }

    static func subscriptionPeriodUnit(for unit: Product.SubscriptionPeriod.Unit) -> SubscriptionPeriod.Unit {
        switch unit {
        case .day: .day
        case .week: .week
        case .month: .month
        case .year: .year
        @unknown default: .day
        }
    }
}

enum StoreKitClientKey: DependencyKey {
    static let liveValue: any StoreKitClientProtocol = StoreKitClient()
}
