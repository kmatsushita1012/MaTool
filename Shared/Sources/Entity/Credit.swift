import Foundation

public struct CreditAccount: Entity, Identifiable {
    public let storeId: Store.ID
    public var balance: Int
    @NullEncodable public var lastPurchasedAt: Date?
    public var id: String { storeId }

    public init(storeId: Store.ID, balance: Int, lastPurchasedAt: Date? = nil) {
        self.storeId = storeId
        self.balance = balance
        self.lastPurchasedAt = lastPurchasedAt
    }
}

public enum PurchaseRefundStatus: String, Entity {
    case active
    case refunded
}

public struct PurchaseRecord: Entity, Identifiable {
    public let transactionId: String
    @NullEncodable public var storeId: Store.ID?
    @NullEncodable public var appAccountToken: UUID?
    public let productId: String
    // Legacy Credit fields remain until Backend and iOS migrate to Sponsorship.
    public let creditedAmount: Int
    public let purchasedAt: Date
    public let environment: String
    public var creditGranted: Bool
    public var refundStatus: PurchaseRefundStatus
    public var refundDeductedCredits: Int
    @NullEncodable public var lastRefundEventSignedDate: Date?
    @NullEncodable public var refundedAt: Date?
    // Optional during the staged migration so legacy and notification-first records decode safely.
    @NullEncodable public var originalTransactionId: String?
    @NullEncodable public var festivalId: Festival.ID?
    @NullEncodable public var editionId: Edition.ID?
    // Verified Sponsorship purchases populate the plan; legacy Credit records may not have one.
    @NullEncodable public var plan: SponsorshipPlan?
    @NullEncodable public var expiresAt: Date?
    public var id: String { transactionId }

    public init(
        transactionId: String,
        storeId: Store.ID?,
        appAccountToken: UUID?,
        productId: String,
        creditedAmount: Int,
        purchasedAt: Date,
        environment: String,
        creditGranted: Bool = false,
        refundStatus: PurchaseRefundStatus = .active,
        refundDeductedCredits: Int = 0,
        lastRefundEventSignedDate: Date? = nil,
        refundedAt: Date? = nil,
        originalTransactionId: String? = nil,
        festivalId: Festival.ID? = nil,
        editionId: Edition.ID? = nil,
        plan: SponsorshipPlan? = nil,
        expiresAt: Date? = nil
    ) {
        self.transactionId = transactionId
        self.storeId = storeId
        self.appAccountToken = appAccountToken
        self.productId = productId
        self.creditedAmount = creditedAmount
        self.purchasedAt = purchasedAt
        self.environment = environment
        self.creditGranted = creditGranted
        self.refundStatus = refundStatus
        self.refundDeductedCredits = refundDeductedCredits
        self.lastRefundEventSignedDate = lastRefundEventSignedDate
        self.refundedAt = refundedAt
        self.originalTransactionId = originalTransactionId
        self.festivalId = festivalId
        self.editionId = editionId
        self.plan = plan
        self.expiresAt = expiresAt
    }
}

public struct PurchaseHistoryItem: DTO, Identifiable {
    public let transactionId: String
    public let productId: String
    // Legacy Credit field remains until the purchase history endpoint migrates.
    public let creditedAmount: Int
    public let purchasedAt: Date
    @NullEncodable public var festivalId: Festival.ID?
    @NullEncodable public var editionId: Edition.ID?
    @NullEncodable public var plan: SponsorshipPlan?
    public var id: String { transactionId }

    public init(
        transactionId: String,
        productId: String,
        creditedAmount: Int,
        purchasedAt: Date,
        festivalId: Festival.ID? = nil,
        editionId: Edition.ID? = nil,
        plan: SponsorshipPlan? = nil
    ) {
        self.transactionId = transactionId
        self.productId = productId
        self.creditedAmount = creditedAmount
        self.purchasedAt = purchasedAt
        self.festivalId = festivalId
        self.editionId = editionId
        self.plan = plan
    }
}

public struct PurchaseClaimRequest: DTO {
    public let signedTransactionInfo: String
    @NullEncodable public var festivalId: Festival.ID?
    @NullEncodable public var name: String?

    public init(
        signedTransactionInfo: String,
        festivalId: Festival.ID? = nil,
        name: String? = nil
    ) {
        self.signedTransactionInfo = signedTransactionInfo
        self.festivalId = festivalId
        self.name = name
    }
}

public struct PurchaseResult: DTO {
    public let transactionId: String
    @NullEncodable public var sponsorship: Sponsorship?
    // Legacy Credit response fields remain until the purchase endpoint migrates.
    public let creditedAmount: Int
    public let balance: Int

    public init(transactionId: String, creditedAmount: Int, balance: Int) {
        self.transactionId = transactionId
        self.sponsorship = nil
        self.creditedAmount = creditedAmount
        self.balance = balance
    }

    public init(transactionId: String, sponsorship: Sponsorship) {
        self.transactionId = transactionId
        self.sponsorship = sponsorship
        self.creditedAmount = 0
        self.balance = 0
    }
}

public struct AppStoreNotificationRequest: DTO {
    public let signedPayload: String
    public init(signedPayload: String) { self.signedPayload = signedPayload }
}
