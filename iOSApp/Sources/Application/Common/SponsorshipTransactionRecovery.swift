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
    dataFetcher: any SponsorshipDataFetcherProtocol
) async throws -> SponsorshipTransactionRecoveryResult {
    guard let sponsorshipProductID = SponsorshipProductID(rawValue: transaction.productId),
          isOwned(
              transaction: transaction,
              sponsorshipProductID: sponsorshipProductID,
              draft: draft,
              userRole: userRole
          ) else {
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
        return .requiresInput(transactionId: transaction.transactionId, productId: sponsorshipProductID)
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
    sponsorshipProductID: SponsorshipProductID,
    draft: SponsorshipPurchaseDraft?,
    userRole: UserRole
) -> Bool {
    if let draft {
        guard draft.productId == sponsorshipProductID,
              draft.appAccountToken == transaction.appAccountToken,
              draft.transactionId == nil || draft.transactionId == transaction.transactionId else {
            return false
        }
        switch (draft.ownerId, userRole) {
        case (nil, .guest):
            return isSilverProduct(sponsorshipProductID)
        case let (.some(ownerId), .advertiser(currentOwnerId)):
            return ownerId == currentOwnerId
                && UUID(uuidString: ownerId) == transaction.appAccountToken
                && isAdvertiserProduct(sponsorshipProductID)
        default:
            return false
        }
    }

    if case .advertiser(let ownerId) = userRole {
        return UUID(uuidString: ownerId) == transaction.appAccountToken
            && isAdvertiserProduct(sponsorshipProductID)
    }
    if case .guest = userRole {
        return isSilverProduct(sponsorshipProductID)
    }
    return false
}

private func isSilverProduct(_ productID: SponsorshipProductID) -> Bool {
    productID == .silverSingle || productID == .silverAnnual
}

private func isAdvertiserProduct(_ productID: SponsorshipProductID) -> Bool {
    productID == .goldSingle
        || productID == .goldAnnual
        || productID == .platinumSingle
        || productID == .platinumAnnual
}
