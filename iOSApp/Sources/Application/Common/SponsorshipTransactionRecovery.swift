import Foundation
import Shared

enum SponsorshipTransactionRecoveryResult: Equatable, Sendable {
    case claimed(PurchaseResult)
    case alreadyClaimed(PurchaseLookupResponse)
    case requiresInput(transactionId: String, productId: SponsorshipProductID)
    case revoked(transactionId: String)
    case failed(transactionId: String, error: AppError)
    case ignored
}

func recoverSponsorshipTransaction(
    _ transaction: StoreKitTransactionInfo,
    draft: SponsorshipPurchaseDraft?,
    userRole: UserRole,
    storeKitClient: any StoreKitClientProtocol,
    dataFetcher: any SponsorshipDataFetcherProtocol,
    knownLookup: PurchaseLookupResponse? = nil
) async throws -> SponsorshipTransactionRecoveryResult {
    let initialAction = selectSponsorshipRecoveryAction(
        productID: transaction.productId,
        transactionId: transaction.transactionId,
        transactionToken: transaction.appAccountToken,
        isRevoked: transaction.revocationDate != nil,
        draft: draft,
        userRole: userRole,
        lookup: nil
    )
    switch initialAction {
    case .ignored:
        return .ignored
    case .revoked:
        return .revoked(transactionId: transaction.transactionId)
    case .lookup:
        break
    case .alreadyClaimed, .missingKnownName, .requiresInput, .claim:
        return .ignored
    }
    guard let sponsorshipProductID = SponsorshipProductID(rawValue: transaction.productId) else {
        return .ignored
    }

    let lookup: PurchaseLookupResponse
    if let knownLookup {
        lookup = knownLookup
    } else {
        lookup = try await dataFetcher.lookup(signedTransactionInfo: transaction.signedTransactionInfo)
    }
    let action = selectSponsorshipRecoveryAction(
        productID: transaction.productId,
        transactionId: transaction.transactionId,
        transactionToken: transaction.appAccountToken,
        isRevoked: transaction.revocationDate != nil,
        draft: draft,
        userRole: userRole,
        lookup: lookup
    )
    switch action {
    case .ignored:
        return .ignored
    case .revoked:
        return .revoked(transactionId: transaction.transactionId)
    case .lookup:
        return .ignored
    case .alreadyClaimed:
        await storeKitClient.finish(transactionId: transaction.transactionId)
        return .alreadyClaimed(lookup)
    case .missingKnownName:
        throw AppError.validation(.badRequest("既知の協賛系列に掲載名がありません。"))
    case .requiresInput:
        return .requiresInput(transactionId: transaction.transactionId, productId: sponsorshipProductID)
    case .claim(let festivalId, let name):
        let result = try await dataFetcher.claim(
            festivalId: festivalId,
            signedTransactionInfo: transaction.signedTransactionInfo,
            name: name
        )
        await storeKitClient.finish(transactionId: transaction.transactionId)
        return .claimed(result)
    }
}
