import AppStoreServerLibrary
import Dependencies
import Foundation
import Shared

enum AppStoreClientKey: DependencyKey {
    static let liveValue: any AppStoreClientProtocol = AppStoreClient()
}

extension DependencyValues {
    var appStoreClient: any AppStoreClientProtocol {
        get { self[AppStoreClientKey.self] }
        set { self[AppStoreClientKey.self] = newValue }
    }
}

protocol AppStoreClientProtocol: Sendable {
    func verifyPurchase(signedTransactionInfo: String) async throws -> VerifiedPurchase
    func currentPurchase(transactionId: String, environment: String) async throws -> VerifiedPurchase
    func activeSubscriptions(originalTransactionId: String, environment: String) async throws -> [VerifiedPurchase]
    func verifyNotification(signedPayload: String) async throws -> VerifiedPurchaseNotification
}

struct VerifiedPurchase: Sendable, Equatable {
    let transactionId: String
    let originalTransactionId: String
    let appAccountToken: UUID?
    let productId: String
    let purchasedAt: Date
    let expiresAt: Date?
    let entitlementExpiresAt: Date?
    let environment: String
    let revocationDate: Date?
    let isConsumable: Bool

    init(
        transactionId: String,
        originalTransactionId: String? = nil,
        appAccountToken: UUID?,
        productId: String,
        purchasedAt: Date,
        expiresAt: Date? = nil,
        entitlementExpiresAt: Date? = nil,
        environment: String,
        revocationDate: Date?,
        isConsumable: Bool
    ) {
        self.transactionId = transactionId
        self.originalTransactionId = originalTransactionId ?? transactionId
        self.appAccountToken = appAccountToken
        self.productId = productId
        self.purchasedAt = purchasedAt
        self.expiresAt = expiresAt
        self.entitlementExpiresAt = entitlementExpiresAt
        self.environment = environment
        self.revocationDate = revocationDate
        self.isConsumable = isConsumable
    }
}

enum VerifiedPurchaseNotificationType: Sendable, Equatable {
    case subscribed
    case didRenew
    case refund
    case refundReversed
    case other
}

struct VerifiedPurchaseNotification: Sendable, Equatable {
    let notificationUUID: String?
    let type: VerifiedPurchaseNotificationType
    let signedDate: Date
    let purchase: VerifiedPurchase?
}

struct AppStoreClient: AppStoreClientProtocol {
    @Dependency(\.advertisingEnvironment) private var advertisingEnvironment

    func verifyPurchase(signedTransactionInfo: String) async throws -> VerifiedPurchase {
        guard AppStoreSignedDataHeaderValidator.isSafe(signedTransactionInfo) else {
            throw Error.badRequest("Apple の購入署名の形式が不正です。")
        }
        let verifier = try makeVerifier()
        let decoded: JWSTransactionDecodedPayload
        switch await verifier.verifyAndDecodeTransaction(signedTransaction: signedTransactionInfo) {
        case .valid(let transaction): decoded = transaction
        case .invalid: throw Error.badRequest("Apple の購入署名を検証できませんでした。")
        }
        let purchase = try verifiedPurchase(from: decoded)
        guard isSupportedTransaction(decoded, productId: purchase.productId, config: advertisingEnvironment) else {
            throw Error.badRequest("購入取引の内容が不正です。")
        }
        return purchase
    }

    func currentPurchase(transactionId: String, environment: String) async throws -> VerifiedPurchase {
        let config = advertisingEnvironment
        guard environment == config.appStoreEnvironment.rawValue else {
            throw Error.badRequest("購入取引の環境が一致しません。")
        }
        let apiClient = try makeAppStoreServerAPIClient(environment: config.appStoreEnvironment, config: config)
        let result = await apiClient.getTransactionInfo(transactionId: transactionId)
        guard case .success(let response) = result,
            let signedTransactionInfo = response.signedTransactionInfo
        else {
            throw Error.internalServerError("Apple から現在の購入状態を取得できませんでした。")
        }
        guard AppStoreSignedDataHeaderValidator.isSafe(signedTransactionInfo) else {
            throw Error.internalServerError("Apple の現在の購入情報の形式が不正です。")
        }

        let verifier = try makeVerifier()
        let decoded: JWSTransactionDecodedPayload
        switch await verifier.verifyAndDecodeTransaction(signedTransaction: signedTransactionInfo) {
        case .valid(let transaction): decoded = transaction
        case .invalid: throw Error.internalServerError("Apple の現在の購入情報を検証できませんでした。")
        }
        let purchase = try verifiedPurchase(from: decoded)
        guard isSupportedTransaction(decoded, productId: purchase.productId, config: advertisingEnvironment),
            purchase.transactionId == transactionId,
            purchase.environment == environment,
            decoded.quantity == 1
        else {
            throw Error.conflict("Apple の現在の取引情報が購入情報と一致しません。")
        }
        return purchase
    }

    func activeSubscriptions(originalTransactionId: String, environment: String) async throws -> [VerifiedPurchase] {
        let config = advertisingEnvironment
        guard environment == config.appStoreEnvironment.rawValue else {
            throw Error.badRequest("購入取引の環境が一致しません。")
        }
        let apiClient = try makeAppStoreServerAPIClient(environment: config.appStoreEnvironment, config: config)
        let result = await apiClient.getAllSubscriptionStatuses(
            anyTransactionId: originalTransactionId,
            status: [.active, .billingGracePeriod]
        )
        guard case .success(let response) = result,
            response.environment?.rawValue == environment,
            response.bundleId == config.appStoreBundleId,
            config.appStoreAppId.map({ response.appAppleId == $0 }) ?? true
        else {
            throw Error.internalServerError("Apple から現在の契約状態を取得できませんでした。")
        }

        let verifier = try makeVerifier()
        return try await verifiedSubscriptions(
            response: response,
            originalTransactionId: originalTransactionId,
            environment: environment,
            config: config,
            verifyTransaction: { await verifier.verifyAndDecodeTransaction(signedTransaction: $0) },
            verifyRenewalInfo: { await verifier.verifyAndDecodeRenewalInfo(signedRenewalInfo: $0) }
        )
    }

    func verifiedSubscriptions(
        response: StatusResponse,
        originalTransactionId: String,
        environment: String,
        config: AdvertisingEnvironment,
        verifyTransaction: @Sendable (String) async -> VerificationResult<JWSTransactionDecodedPayload>,
        verifyRenewalInfo: @Sendable (String) async -> VerificationResult<JWSRenewalInfoDecodedPayload>
    ) async throws -> [VerifiedPurchase] {
        guard response.environment?.rawValue == environment,
            response.bundleId == config.appStoreBundleId,
            config.appStoreAppId.map({ response.appAppleId == $0 }) ?? true
        else {
            throw Error.internalServerError("Apple から現在の契約状態を取得できませんでした。")
        }

        var purchases: [VerifiedPurchase] = []
        for subscriptionGroup in response.data ?? [] {
            for lastTransaction in subscriptionGroup.lastTransactions ?? [] {
                guard lastTransaction.originalTransactionId == originalTransactionId else { continue }
                guard let status = lastTransaction.status,
                    status == .active || status == .billingGracePeriod,
                    let signedTransactionInfo = lastTransaction.signedTransactionInfo
                else {
                    throw Error.internalServerError("Apple の現在の契約状態を検証できませんでした。")
                }
                guard AppStoreSignedDataHeaderValidator.isSafe(signedTransactionInfo) else {
                    throw Error.internalServerError("Apple の現在の購入情報の形式が不正です。")
                }

                let decoded: JWSTransactionDecodedPayload
                switch await verifyTransaction(signedTransactionInfo) {
                case .valid(let transaction): decoded = transaction
                case .invalid:
                    throw Error.internalServerError("Apple の現在の購入情報を検証できませんでした。")
                }
                let verified = try verifiedPurchase(from: decoded)
                guard verified.originalTransactionId == originalTransactionId,
                    verified.environment == environment,
                    decoded.type == .autoRenewableSubscription,
                    decoded.quantity == 1
                else {
                    throw Error.conflict("Apple の現在の取引情報が購入情報と一致しません。")
                }
                let entitlementExpiresAt: Date
                switch status {
                case .active:
                    guard let expiresAt = verified.expiresAt else {
                        throw Error.internalServerError("Apple の現在の契約期限を取得できませんでした。")
                    }
                    entitlementExpiresAt = expiresAt
                case .billingGracePeriod:
                    guard let signedRenewalInfo = lastTransaction.signedRenewalInfo else {
                        throw Error.internalServerError("Apple の猶予期間情報を取得できませんでした。")
                    }
                    guard AppStoreSignedDataHeaderValidator.isSafe(signedRenewalInfo) else {
                        throw Error.internalServerError("Apple の猶予期間情報の形式が不正です。")
                    }
                    let renewalInfo: JWSRenewalInfoDecodedPayload
                    switch await verifyRenewalInfo(signedRenewalInfo) {
                    case .valid(let renewal): renewalInfo = renewal
                    case .invalid:
                        throw Error.internalServerError("Apple の猶予期間情報を検証できませんでした。")
                    }
                    guard renewalInfo.originalTransactionId == originalTransactionId,
                        renewalInfo.environment?.rawValue == environment,
                        let gracePeriodExpiresDate = renewalInfo.gracePeriodExpiresDate
                    else {
                        throw Error.conflict("Apple の猶予期間情報が購入情報と一致しません。")
                    }
                    entitlementExpiresAt = gracePeriodExpiresDate
                default:
                    throw Error.internalServerError("Apple の現在の契約状態を検証できませんでした。")
                }
                purchases.append(
                    VerifiedPurchase(
                        transactionId: verified.transactionId,
                        originalTransactionId: verified.originalTransactionId,
                        appAccountToken: verified.appAccountToken,
                        productId: verified.productId,
                        purchasedAt: verified.purchasedAt,
                        expiresAt: verified.expiresAt,
                        entitlementExpiresAt: entitlementExpiresAt,
                        environment: verified.environment,
                        revocationDate: verified.revocationDate,
                        isConsumable: verified.isConsumable
                    ))
            }
        }
        return purchases
    }

    func verifyNotification(signedPayload: String) async throws -> VerifiedPurchaseNotification {
        guard AppStoreSignedDataHeaderValidator.isSafe(signedPayload) else {
            throw Error.badRequest("Apple の通知署名の形式が不正です。")
        }
        let verifier = try makeVerifier()
        let notification: ResponseBodyV2DecodedPayload
        switch await verifier.verifyAndDecodeNotification(signedPayload: signedPayload) {
        case .valid(let decoded): notification = decoded
        case .invalid: throw Error.badRequest("Apple の通知署名を検証できませんでした。")
        }
        guard let signedDate = notification.signedDate,
            let notificationType = notification.notificationType
        else {
            throw Error.badRequest("Apple 通知の内容が不正です。")
        }

        let type: VerifiedPurchaseNotificationType
        switch notificationType {
        case .subscribed: type = .subscribed
        case .didRenew: type = .didRenew
        case .refund: type = .refund
        case .refundReversed: type = .refundReversed
        default: type = .other
        }
        guard type != .other else {
            return VerifiedPurchaseNotification(
                notificationUUID: notification.notificationUUID,
                type: .other,
                signedDate: signedDate,
                purchase: nil
            )
        }

        guard let signedTransaction = notification.data?.signedTransactionInfo else {
            throw Error.badRequest("Apple 通知に取引情報がありません。")
        }
        guard AppStoreSignedDataHeaderValidator.isSafe(signedTransaction) else {
            throw Error.badRequest("Apple 通知内の取引署名の形式が不正です。")
        }
        let purchase: VerifiedPurchase
        switch await verifier.verifyAndDecodeTransaction(signedTransaction: signedTransaction) {
        case .valid(let transaction):
            let config = advertisingEnvironment
            guard let productId = transaction.productId,
                isSupportedTransaction(transaction, productId: productId, config: config)
            else {
                return VerifiedPurchaseNotification(
                    notificationUUID: notification.notificationUUID,
                    type: .other,
                    signedDate: signedDate,
                    purchase: nil
                )
            }
            if type == .subscribed || type == .didRenew,
                config.sponsorshipProducts[productId]?.kind != .annual
            {
                return VerifiedPurchaseNotification(
                    notificationUUID: notification.notificationUUID,
                    type: .other,
                    signedDate: signedDate,
                    purchase: nil
                )
            }
            guard let transactionId = transaction.transactionId, !transactionId.isEmpty,
                let originalTransactionId = transaction.originalTransactionId,
                let purchasedAt = transaction.purchaseDate,
                transaction.environment != nil
            else {
                throw Error.badRequest("Apple 通知の取引情報が不完全です。")
            }
            purchase = VerifiedPurchase(
                transactionId: transactionId,
                originalTransactionId: originalTransactionId,
                appAccountToken: transaction.appAccountToken,
                productId: productId,
                purchasedAt: purchasedAt,
                expiresAt: transaction.expiresDate,
                environment: transaction.environment?.rawValue ?? "",
                revocationDate: transaction.revocationDate,
                isConsumable: transaction.type == .consumable
            )
        case .invalid:
            throw Error.badRequest("Apple 通知内の取引署名を検証できませんでした。")
        }
        return VerifiedPurchaseNotification(
            notificationUUID: notification.notificationUUID,
            type: type,
            signedDate: signedDate,
            purchase: purchase
        )
    }

    private func makeVerifier() throws -> SignedDataVerifier {
        let config = advertisingEnvironment
        guard !config.appStoreBundleId.isEmpty, !config.appleRootCertificates.isEmpty else {
            throw Error.internalServerError("App Store 検証設定が不足しています。")
        }
        return try SignedDataVerifier(
            rootCertificates: config.appleRootCertificates,
            bundleId: config.appStoreBundleId,
            appAppleId: config.appStoreAppId,
            environment: config.appStoreEnvironment,
            enableOnlineChecks: true
        )
    }

    private func verifiedPurchase(from transaction: JWSTransactionDecodedPayload) throws -> VerifiedPurchase {
        guard let transactionId = transaction.transactionId, !transactionId.isEmpty,
            let productId = transaction.productId, !productId.isEmpty,
            let originalTransactionId = transaction.originalTransactionId,
            let purchasedAt = transaction.purchaseDate,
            let environment = transaction.environment
        else {
            throw Error.badRequest("購入取引の内容が不正です。")
        }
        return VerifiedPurchase(
            transactionId: transactionId,
            originalTransactionId: originalTransactionId,
            appAccountToken: transaction.appAccountToken,
            productId: productId,
            purchasedAt: purchasedAt,
            expiresAt: transaction.expiresDate,
            environment: environment.rawValue,
            revocationDate: transaction.revocationDate,
            isConsumable: transaction.type == .consumable
        )
    }

    private func isSupportedTransaction(
        _ transaction: JWSTransactionDecodedPayload,
        productId: String,
        config: AdvertisingEnvironment
    ) -> Bool {
        guard transaction.quantity == 1 else { return false }
        if let product = config.sponsorshipProducts[productId] {
            return (product.kind == .singleYear && transaction.type == .nonRenewingSubscription)
                || (product.kind == .annual && transaction.type == .autoRenewableSubscription)
        }
        return config.productCredits[productId] != nil && transaction.type == .consumable
    }
}

enum AppStoreSignedDataHeaderValidator {
    static let maximumEncodedHeaderLength = 64 * 1024
    static let maximumJSONNestingDepth = 32

    static func isSafe(_ signedData: String) -> Bool {
        let segments = signedData.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3,
            let encodedHeader = segments.first,
            !encodedHeader.isEmpty,
            encodedHeader.utf8.count <= maximumEncodedHeaderLength,
            encodedHeader.utf8.allSatisfy(isBase64URLCharacter)
        else {
            return false
        }

        let base64Header = String(encodedHeader)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let paddingCount = (4 - base64Header.utf8.count % 4) % 4
        guard paddingCount != 3,
            let headerJSON = Data(base64Encoded: base64Header + String(repeating: "=", count: paddingCount)),
            !headerJSON.isEmpty
        else {
            return false
        }

        return hasSafeJSONStructure(headerJSON)
    }

    private static func isBase64URLCharacter(_ byte: UInt8) -> Bool {
        (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte)
            || (0x30...0x39).contains(byte) || byte == 0x2D || byte == 0x5F
    }

    private static func hasSafeJSONStructure(_ data: Data) -> Bool {
        var isInsideString = false
        var isEscaped = false
        var openContainers: [UInt8] = []

        // JWTKit 5.2.0 converts integral header numbers from Double to Int without a range check.
        // App Store signed-data headers use string metadata, so reject JSON numbers before its parser.
        // Bound container depth before JWTKit recursively decodes the header.
        for byte in data {
            if isInsideString {
                if isEscaped {
                    isEscaped = false
                } else if byte == 0x5C {
                    isEscaped = true
                } else if byte == 0x22 {
                    isInsideString = false
                }
            } else if byte == 0x22 {
                isInsideString = true
            } else if byte == 0x2D || (0x30...0x39).contains(byte) {
                return false
            } else if byte == 0x7B || byte == 0x5B {
                guard openContainers.count < maximumJSONNestingDepth else { return false }
                openContainers.append(byte)
            } else if byte == 0x7D || byte == 0x5D {
                guard let openingContainer = openContainers.popLast(),
                    (openingContainer == 0x7B && byte == 0x7D)
                        || (openingContainer == 0x5B && byte == 0x5D)
                else {
                    return false
                }
            }
        }

        return !isInsideString && !isEscaped && openContainers.isEmpty
    }
}

func makeAppStoreServerAPIClient(environment: AppStoreEnvironment, config: AdvertisingEnvironment) throws
    -> AppStoreServerAPIClient
{
    guard !config.appStoreAPIKeyId.isEmpty,
        !config.appStoreAPIIssuerId.isEmpty,
        let keyData = Data(base64Encoded: config.appStoreAPIPrivateKeyBase64),
        let privateKey = String(data: keyData, encoding: .utf8),
        !privateKey.isEmpty
    else {
        throw Error.internalServerError("App Store Server API の認証設定が不足しています。")
    }
    return try AppStoreServerAPIClient(
        signingKey: privateKey,
        keyId: config.appStoreAPIKeyId,
        issuerId: config.appStoreAPIIssuerId,
        bundleId: config.appStoreBundleId,
        environment: environment
    )
}
