import Foundation
import Shared

enum SponsorshipPurchaserValidationError: Error, Equatable, Sendable {
    case guestRequired
    case advertiserRequired
    case invalidAdvertiserID
    case appAccountTokenMismatch
}

struct SponsorshipPurchaserIdentity: Equatable, Sendable {
    let ownerId: String?
    let appAccountToken: UUID
}

func validateSponsorshipPurchaser(
    productID: SponsorshipProductID,
    userRole: UserRole,
    appAccountToken: UUID
) -> Result<SponsorshipPurchaserIdentity, SponsorshipPurchaserValidationError> {
    switch (productID.plan, userRole) {
    case (.silver, .guest):
        return .success(SponsorshipPurchaserIdentity(ownerId: nil, appAccountToken: appAccountToken))
    case (.silver, _):
        return .failure(.guestRequired)
    case (.gold, .advertiser(let ownerId)), (.platinum, .advertiser(let ownerId)):
        guard let ownerToken = UUID(uuidString: ownerId) else {
            return .failure(.invalidAdvertiserID)
        }
        guard ownerToken == appAccountToken else {
            return .failure(.appAccountTokenMismatch)
        }
        return .success(SponsorshipPurchaserIdentity(ownerId: ownerId, appAccountToken: ownerToken))
    default:
        return .failure(.advertiserRequired)
    }
}

func ownsSponsorshipTransaction(
    productID: SponsorshipProductID?,
    transactionToken: UUID?,
    transactionId: String,
    draft: SponsorshipPurchaseDraft?,
    userRole: UserRole
) -> Bool {
    guard let productID, let transactionToken else { return false }
    if let draft {
        guard draft.productId == productID,
            draft.appAccountToken == transactionToken,
            draft.transactionId == nil || draft.transactionId == transactionId
        else {
            return false
        }
        switch (draft.ownerId, productID.plan, userRole) {
        case (nil, .silver, .guest):
            return true
        case let (.some(draftOwnerId), .gold, .advertiser(currentOwnerId)),
            let (.some(draftOwnerId), .platinum, .advertiser(currentOwnerId)):
            return draftOwnerId == currentOwnerId
                && UUID(uuidString: draftOwnerId) == transactionToken
        default:
            return false
        }
    }

    switch (productID.plan, userRole) {
    case (.silver, .guest):
        return true
    case let (.gold, .advertiser(ownerId)), let (.platinum, .advertiser(ownerId)):
        return UUID(uuidString: ownerId) == transactionToken
    default:
        return false
    }
}

enum SponsorshipDraftMatch: Equatable, Sendable {
    case none
    case unique(SponsorshipPurchaseDraft)
    case ambiguous
}

func matchingSponsorshipPurchaseDrafts(
    productID: SponsorshipProductID,
    ownerId: String?,
    appAccountToken: UUID,
    drafts: [SponsorshipPurchaseDraft]
) -> [SponsorshipPurchaseDraft] {
    drafts.filter {
        $0.productId == productID && $0.ownerId == ownerId && $0.appAccountToken == appAccountToken
    }
}

func selectSponsorshipPurchaseDraft(
    from drafts: [SponsorshipPurchaseDraft],
    unfinishedTransactionIDs: Set<String>
) -> SponsorshipDraftMatch {
    let unfinishedLinked = drafts.filter {
        guard let transactionId = $0.transactionId else { return false }
        return unfinishedTransactionIDs.contains(transactionId)
    }
    if unfinishedLinked.count == 1, let draft = unfinishedLinked.first {
        return .unique(draft)
    }

    let unlinked = drafts.filter { $0.transactionId == nil }
    if unlinked.count == 1, let draft = unlinked.first {
        return .unique(draft)
    }
    if drafts.count == 1, let draft = drafts.first {
        return .unique(draft)
    }
    return drafts.isEmpty ? .none : .ambiguous
}

func matchSponsorshipTransactionDraft(
    transactionId: String,
    drafts: [SponsorshipPurchaseDraft]
) -> SponsorshipDraftMatch {
    let matches = drafts.filter { $0.transactionId == transactionId }
    guard matches.count <= 1 else { return .ambiguous }
    guard let draft = matches.first else { return .none }
    return .unique(draft)
}

func matchUnlinkedSponsorshipDraft(
    festivalId: Festival.ID,
    productID: SponsorshipProductID,
    name: String,
    ownerId: String?,
    appAccountToken: UUID?,
    drafts: [SponsorshipPurchaseDraft]
) -> SponsorshipDraftMatch {
    let matches = drafts.filter {
        $0.transactionId == nil
            && $0.festivalId == festivalId
            && $0.productId == productID
            && $0.name == name
            && $0.ownerId == ownerId
            && (appAccountToken == nil || $0.appAccountToken == appAccountToken)
    }
    guard matches.count <= 1 else { return .ambiguous }
    guard let draft = matches.first else { return .none }
    return .unique(draft)
}

func replacingSponsorshipPurchaseDraft(
    _ draft: SponsorshipPurchaseDraft,
    in drafts: [SponsorshipPurchaseDraft]
) -> [SponsorshipPurchaseDraft] {
    var updated = drafts
    if let index = updated.firstIndex(where: {
        $0.festivalId == draft.festivalId
            && $0.productId == draft.productId
            && $0.ownerId == draft.ownerId
            && $0.appAccountToken == draft.appAccountToken
            && ($0.transactionId == nil || $0.transactionId == draft.transactionId)
    }) {
        updated[index] = draft
    } else {
        updated.append(draft)
    }
    return updated
}

enum SponsorshipRecoveryAction: Equatable, Sendable {
    case ignored
    case revoked
    case lookup
    case alreadyClaimed
    case missingKnownName
    case requiresInput
    case claim(festivalId: Festival.ID, name: String)
}

func selectSponsorshipRecoveryAction(
    productID: String,
    transactionId: String,
    transactionToken: UUID?,
    isRevoked: Bool,
    draft: SponsorshipPurchaseDraft?,
    userRole: UserRole,
    lookup: PurchaseLookupResponse?
) -> SponsorshipRecoveryAction {
    guard
        ownsSponsorshipTransaction(
            productID: SponsorshipProductID(rawValue: productID),
            transactionToken: transactionToken,
            transactionId: transactionId,
            draft: draft,
            userRole: userRole
        )
    else {
        return .ignored
    }
    if isRevoked { return .revoked }
    guard let lookup else { return .lookup }
    if lookup.isClaimed { return .alreadyClaimed }
    if let knownFestivalId = lookup.festivalId {
        guard let knownName = lookup.name, !knownName.isEmpty else { return .missingKnownName }
        return .claim(festivalId: knownFestivalId, name: knownName)
    }
    if let draft {
        return .claim(festivalId: draft.festivalId, name: draft.name)
    }
    return .requiresInput
}

struct SponsorshipGrantSnapshot: Equatable, Sendable {
    let festivalId: Festival.ID
    let editionId: Edition.ID
    let revokedAt: Date?
}

struct SponsorshipAnnualContractSnapshot: Equatable, Sendable {
    let productID: String
    let festivalId: Festival.ID?
    let expirationDate: Date?
    let revocationDate: Date?
}

enum SponsorshipPurchaseEligibilityFailure: Equatable, Sendable {
    case missingEdition
    case platinumUnavailable
    case existingSponsorship
    case entitlementEditionChanged
    case unverifiedAnnualContract
    case annualContractAtAnotherFestival
    case annualContractAlreadyActive
}

func isActiveSponsorshipAnnualContract(
    productID: String,
    candidateProductID: String,
    expirationDate: Date?,
    revocationDate: Date?,
    now: Date
) -> Bool {
    productID == candidateProductID
        && (expirationDate ?? .distantFuture) > now
        && revocationDate == nil
}

func validateSponsorshipAvailability(
    productID: SponsorshipProductID,
    editionId: Edition.ID,
    platinumCount: Int
) -> SponsorshipPurchaseEligibilityFailure? {
    guard !editionId.isEmpty else { return .missingEdition }
    if productID.plan == .platinum && platinumCount >= 20 { return .platinumUnavailable }
    return nil
}

func evaluateSponsorshipPurchaseEligibility(
    productID: SponsorshipProductID,
    festivalId: Festival.ID,
    editionId: Edition.ID,
    platinumCount: Int,
    advertiserGrants: [SponsorshipGrantSnapshot],
    silverEntitlementEditionId: Edition.ID?,
    silverEntitlementPlan: SponsorshipPlan?,
    annualContracts: [SponsorshipAnnualContractSnapshot],
    now: Date
) -> SponsorshipPurchaseEligibilityFailure? {
    if let availabilityFailure = validateSponsorshipAvailability(
        productID: productID,
        editionId: editionId,
        platinumCount: platinumCount
    ) {
        return availabilityFailure
    }

    if productID.plan == .silver {
        guard silverEntitlementEditionId == editionId else { return .entitlementEditionChanged }
        if silverEntitlementPlan != nil { return .existingSponsorship }
    } else if advertiserGrants.contains(where: {
        $0.festivalId == festivalId && $0.editionId == editionId && $0.revokedAt == nil
    }) {
        return .existingSponsorship
    }

    guard productID.purchaseMode == .annual else { return nil }
    let activeContracts = annualContracts.filter {
        isActiveSponsorshipAnnualContract(
            productID: productID.annualProductID.rawValue,
            candidateProductID: $0.productID,
            expirationDate: $0.expirationDate,
            revocationDate: $0.revocationDate,
            now: now
        )
    }
    for contract in activeContracts {
        guard let existingFestivalId = contract.festivalId else { return .unverifiedAnnualContract }
        if existingFestivalId != festivalId { return .annualContractAtAnotherFestival }
        return .annualContractAlreadyActive
    }
    return nil
}
