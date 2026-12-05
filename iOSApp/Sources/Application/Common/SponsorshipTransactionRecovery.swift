import Foundation
import Shared

enum SponsorshipTransactionRecoveryResult: Equatable, Sendable {
    case claimed(PurchaseResult)
    case alreadyClaimed(PurchaseLookupResponse)
    case requiresInput(transactionId: String, productId: String)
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
    productIDs: [SponsorshipProductID: String]
) async throws -> SponsorshipTransactionRecoveryResult {
    guard isOwned(transaction: transaction, draft: draft, userRole: userRole, productIDs: productIDs) else {
        return .ignored
    }
    if transaction.revocationDate != nil {
        return .revoked(transactionId: transaction.transactionId)
    }

    let lookup = try await dataFetcher.lookup(signedTransactionInfo: transaction.signedTransactionInfo)
    if lookup.isClaimed {
        await storeKitClient.finish(transactionId: transaction.transactionId)
        return .alreadyClaimed(lookup)
    }

    let festivalId: Festival.ID
    let name: String
    if let knownFestivalId = lookup.festivalId {
        guard let knownName = lookup.name, !knownName.isEmpty else {
            throw AppError.validation(.badRequest("既知の協賛系列に掲載名がありません。"))
        }
        festivalId = knownFestivalId
        name = knownName
    } else if let draft {
        festivalId = draft.festivalId
        name = draft.name
    } else {
        return .requiresInput(transactionId: transaction.transactionId, productId: transaction.productId)
    }

    let result = try await dataFetcher.claim(
        festivalId: festivalId,
        signedTransactionInfo: transaction.signedTransactionInfo,
        name: name
    )
    await storeKitClient.finish(transactionId: transaction.transactionId)
    return .claimed(result)
}

private func isOwned(
    transaction: StoreKitTransactionInfo,
    draft: SponsorshipPurchaseDraft?,
    userRole: UserRole,
    productIDs: [SponsorshipProductID: String]
) -> Bool {
    if let draft {
        guard draft.productId == transaction.productId,
              draft.appAccountToken == transaction.appAccountToken,
              draft.transactionId == nil || draft.transactionId == transaction.transactionId else {
            return false
        }
        switch (draft.ownerId, userRole) {
        case (nil, .guest):
            return isSilverProduct(transaction.productId, ids: productIDs)
        case let (.some(ownerId), .advertiser(currentOwnerId)):
            return ownerId == currentOwnerId
                && UUID(uuidString: ownerId) == transaction.appAccountToken
                && isAdvertiserProduct(transaction.productId, ids: productIDs)
        default:
            return false
        }
    }

    if case .advertiser(let ownerId) = userRole {
        return UUID(uuidString: ownerId) == transaction.appAccountToken
            && isAdvertiserProduct(transaction.productId, ids: productIDs)
    }
    if case .guest = userRole {
        return isSilverProduct(transaction.productId, ids: productIDs)
    }
    return false
}

private func isSilverProduct(_ productId: String, ids: [SponsorshipProductID: String]) -> Bool {
    productId == ids[.silverSingle] || productId == ids[.silverAnnual]
}

private func isAdvertiserProduct(_ productId: String, ids: [SponsorshipProductID: String]) -> Bool {
    productId == ids[.goldSingle]
        || productId == ids[.goldAnnual]
        || productId == ids[.platinumSingle]
        || productId == ids[.platinumAnnual]
}
