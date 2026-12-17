import Foundation

/// Legacy balance model. Remove with the Credit callers in #478.
@available(*, deprecated, message: "旧Credit残高モデルです。#478の利用側移行後に削除します。")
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
    /// Legacy Credit association, retained only until the Credit migration in #478.
    @available(*, deprecated, message: "旧Credit制度の項目です。#478の利用側移行後に削除します。")
    @NullEncodable public var storeId: Store.ID?
    @NullEncodable public var ownerId: String?
    @NullEncodable public var appAccountToken: UUID?
    public let productId: String
    // Legacy Credit fields remain only to keep the staged Backend/iOS migration buildable (#478).
    @available(*, deprecated, message: "旧Credit制度の項目です。#478の利用側移行後に削除します。")
    public let creditedAmount: Int
    public let purchasedAt: Date
    public let environment: String
    @available(*, deprecated, message: "旧Credit制度の項目です。#478の利用側移行後に削除します。")
    public var creditGranted: Bool
    public var refundStatus: PurchaseRefundStatus
    @available(*, deprecated, message: "旧Credit制度の項目です。#478の利用側移行後に削除します。")
    public var refundDeductedCredits: Int
    @NullEncodable public var lastRefundEventSignedDate: Date?
    @NullEncodable public var refundedAt: Date?
    public let originalTransactionId: String
    @NullEncodable public var festivalId: Festival.ID?
    @NullEncodable public var editionId: Edition.ID?
    // Legacy Credit records have no sponsorship plan; new purchase records always provide one.
    @NullEncodable public var plan: SponsorshipPlan?
    @NullEncodable public var expiresAt: Date?
    public var id: String { transactionId }

    @available(*, deprecated, message: "旧Credit購入向け初期化子です。#478の利用側移行後に削除します。")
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
        ownerId: String? = nil,
        festivalId: Festival.ID? = nil,
        editionId: Edition.ID? = nil,
        plan: SponsorshipPlan? = nil,
        expiresAt: Date? = nil
    ) {
        self.transactionId = transactionId
        self.storeId = storeId
        self.ownerId = ownerId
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
        // Pre-subscription Credit purchases each formed their own transaction series.
        self.originalTransactionId = originalTransactionId ?? transactionId
        self.festivalId = festivalId
        self.editionId = editionId
        self.plan = plan
        self.expiresAt = expiresAt
    }

    public init(
        transactionId: String,
        originalTransactionId: String,
        ownerId: String? = nil,
        appAccountToken: UUID? = nil,
        festivalId: Festival.ID? = nil,
        editionId: Edition.ID? = nil,
        productId: String,
        plan: SponsorshipPlan,
        purchasedAt: Date,
        expiresAt: Date? = nil,
        environment: String,
        refundStatus: PurchaseRefundStatus = .active,
        lastRefundEventSignedDate: Date? = nil,
        refundedAt: Date? = nil
    ) {
        self.transactionId = transactionId
        self.storeId = nil
        self.ownerId = ownerId
        self.appAccountToken = appAccountToken
        self.productId = productId
        self.creditedAmount = 0
        self.purchasedAt = purchasedAt
        self.environment = environment
        self.creditGranted = false
        self.refundStatus = refundStatus
        self.refundDeductedCredits = 0
        self.lastRefundEventSignedDate = lastRefundEventSignedDate
        self.refundedAt = refundedAt
        self.originalTransactionId = originalTransactionId
        self.festivalId = festivalId
        self.editionId = editionId
        self.plan = plan
        self.expiresAt = expiresAt
    }

    private enum CodingKeys: String, CodingKey {
        case transactionId, storeId, ownerId, appAccountToken, productId
        case creditedAmount, purchasedAt, environment, creditGranted, refundStatus
        case refundDeductedCredits, lastRefundEventSignedDate, refundedAt
        case originalTransactionId, festivalId, editionId, plan, expiresAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        transactionId = try container.decode(String.self, forKey: .transactionId)

        let decodedPlan = try container.decodeIfPresent(SponsorshipPlan.self, forKey: .plan)
        let isLegacyCreditRecord =
            decodedPlan == nil
            && container.contains(.storeId)
            && container.contains(.creditedAmount)
            && container.contains(.creditGranted)
            && container.contains(.refundDeductedCredits)

        if isLegacyCreditRecord {
            // Old Credit records had no transaction-series ID; only those records may use this fallback.
            originalTransactionId =
                try container.decodeIfPresent(String.self, forKey: .originalTransactionId) ?? transactionId
            _plan = try container.decode(NullEncodable<SponsorshipPlan>.self, forKey: .plan)
            _storeId = try container.decode(NullEncodable<Store.ID>.self, forKey: .storeId)
            creditedAmount = try container.decode(Int.self, forKey: .creditedAmount)
            creditGranted = try container.decode(Bool.self, forKey: .creditGranted)
            refundDeductedCredits = try container.decode(Int.self, forKey: .refundDeductedCredits)
        } else {
            originalTransactionId = try container.decode(String.self, forKey: .originalTransactionId)
            _plan = NullEncodable(wrappedValue: try container.decode(SponsorshipPlan.self, forKey: .plan))
            _storeId = NullEncodable(wrappedValue: nil)
            creditedAmount = 0
            creditGranted = false
            refundDeductedCredits = 0
        }

        _ownerId = try container.decode(NullEncodable<String>.self, forKey: .ownerId)
        _appAccountToken = try container.decode(NullEncodable<UUID>.self, forKey: .appAccountToken)
        productId = try container.decode(String.self, forKey: .productId)
        purchasedAt = try container.decode(Date.self, forKey: .purchasedAt)
        environment = try container.decode(String.self, forKey: .environment)
        refundStatus = try container.decode(PurchaseRefundStatus.self, forKey: .refundStatus)
        _lastRefundEventSignedDate = try container.decode(NullEncodable<Date>.self, forKey: .lastRefundEventSignedDate)
        _refundedAt = try container.decode(NullEncodable<Date>.self, forKey: .refundedAt)
        _festivalId = try container.decode(NullEncodable<Festival.ID>.self, forKey: .festivalId)
        _editionId = try container.decode(NullEncodable<Edition.ID>.self, forKey: .editionId)
        _expiresAt = try container.decode(NullEncodable<Date>.self, forKey: .expiresAt)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(transactionId, forKey: .transactionId)
        try container.encode(originalTransactionId, forKey: .originalTransactionId)
        try container.encode(_ownerId, forKey: .ownerId)
        try container.encode(_appAccountToken, forKey: .appAccountToken)
        try container.encode(productId, forKey: .productId)
        try container.encode(purchasedAt, forKey: .purchasedAt)
        try container.encode(environment, forKey: .environment)
        try container.encode(refundStatus, forKey: .refundStatus)
        try container.encode(_lastRefundEventSignedDate, forKey: .lastRefundEventSignedDate)
        try container.encode(_refundedAt, forKey: .refundedAt)
        try container.encode(_festivalId, forKey: .festivalId)
        try container.encode(_editionId, forKey: .editionId)
        try container.encode(_plan, forKey: .plan)
        try container.encode(_expiresAt, forKey: .expiresAt)

        // Sponsorship records do not persist the legacy Credit schema fields.
        if plan == nil {
            try container.encode(_storeId, forKey: .storeId)
            try container.encode(creditedAmount, forKey: .creditedAmount)
            try container.encode(creditGranted, forKey: .creditGranted)
            try container.encode(refundDeductedCredits, forKey: .refundDeductedCredits)
        }
    }
}

public struct PurchaseHistoryItem: DTO, Identifiable {
    public let transactionId: String
    public let productId: String
    // Legacy Credit field remains only until the purchase history endpoint migrates (#478).
    @available(*, deprecated, message: "旧Credit購入履歴用です。#478の利用側移行後に削除します。")
    public let creditedAmount: Int
    public let purchasedAt: Date
    @NullEncodable public var festivalId: Festival.ID?
    @NullEncodable public var editionId: Edition.ID?
    @NullEncodable public var plan: SponsorshipPlan?
    public var id: String { transactionId }

    @available(*, deprecated, message: "旧Credit購入履歴向け初期化子です。#478の利用側移行後に削除します。")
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

    public init(
        transactionId: String,
        productId: String,
        purchasedAt: Date,
        plan: SponsorshipPlan,
        festivalId: Festival.ID,
        editionId: Edition.ID
    ) {
        self.transactionId = transactionId
        self.productId = productId
        self.creditedAmount = 0
        self.purchasedAt = purchasedAt
        self.festivalId = festivalId
        self.editionId = editionId
        self.plan = plan
    }

    private enum CodingKeys: String, CodingKey {
        case transactionId, productId, creditedAmount, purchasedAt, festivalId, editionId, plan
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        transactionId = try container.decode(String.self, forKey: .transactionId)
        productId = try container.decode(String.self, forKey: .productId)
        creditedAmount = try container.decodeIfPresent(Int.self, forKey: .creditedAmount) ?? 0
        purchasedAt = try container.decode(Date.self, forKey: .purchasedAt)
        _festivalId = try container.decode(NullEncodable<Festival.ID>.self, forKey: .festivalId)
        _editionId = try container.decode(NullEncodable<Edition.ID>.self, forKey: .editionId)
        _plan = try container.decode(NullEncodable<SponsorshipPlan>.self, forKey: .plan)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(transactionId, forKey: .transactionId)
        try container.encode(productId, forKey: .productId)
        try container.encode(purchasedAt, forKey: .purchasedAt)
        try container.encode(_festivalId, forKey: .festivalId)
        try container.encode(_editionId, forKey: .editionId)
        try container.encode(_plan, forKey: .plan)

        // Confirmed sponsorship history no longer exposes Credit amounts.
        if plan == nil {
            try container.encode(creditedAmount, forKey: .creditedAmount)
        }
    }
}

public struct PurchaseClaimRequest: DTO {
    public let signedTransactionInfo: String
    // Optional only while the existing Credit purchase endpoint remains in service (#478).
    @NullEncodable public var name: String?

    /// Legacy Credit purchase call. New sponsorship claims must provide the listing name.
    @available(*, deprecated, message: "掲載名を伴う協賛購入の初期化子を使ってください。")
    public init(signedTransactionInfo: String) {
        self.signedTransactionInfo = signedTransactionInfo
        self.name = nil
    }

    public init(signedTransactionInfo: String, name: String) {
        self.signedTransactionInfo = signedTransactionInfo
        self.name = name
    }
}

public struct PurchaseResult: DTO {
    public let transactionId: String
    @NullEncodable public var sponsorship: SponsorshipPurchaseReceipt?
    // Legacy Credit response fields remain only until the purchase endpoint migrates (#478).
    @available(*, deprecated, message: "旧Credit購入結果です。#478の利用側移行後に削除します。")
    public let creditedAmount: Int
    @available(*, deprecated, message: "旧Credit購入結果です。#478の利用側移行後に削除します。")
    public let balance: Int

    @available(*, deprecated, message: "旧Credit購入結果向け初期化子です。#478の利用側移行後に削除します。")
    public init(transactionId: String, creditedAmount: Int, balance: Int) {
        self.transactionId = transactionId
        self.sponsorship = nil
        self.creditedAmount = creditedAmount
        self.balance = balance
    }

    public init(transactionId: String, sponsorship: Sponsorship) {
        self.transactionId = transactionId
        self.sponsorship = SponsorshipPurchaseReceipt(sponsorship: sponsorship)
        self.creditedAmount = 0
        self.balance = 0
    }

    private enum CodingKeys: String, CodingKey {
        case transactionId, sponsorship, creditedAmount, balance
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        transactionId = try container.decode(String.self, forKey: .transactionId)
        _sponsorship = try container.decode(NullEncodable<SponsorshipPurchaseReceipt>.self, forKey: .sponsorship)
        creditedAmount = try container.decodeIfPresent(Int.self, forKey: .creditedAmount) ?? 0
        balance = try container.decodeIfPresent(Int.self, forKey: .balance) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(transactionId, forKey: .transactionId)
        try container.encode(_sponsorship, forKey: .sponsorship)

        // Only the legacy Credit endpoint returns balance fields.
        if sponsorship == nil {
            try container.encode(creditedAmount, forKey: .creditedAmount)
            try container.encode(balance, forKey: .balance)
        }
    }
}

public struct AppStoreNotificationRequest: DTO {
    public let signedPayload: String
    public init(signedPayload: String) { self.signedPayload = signedPayload }
}
