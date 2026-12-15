import Foundation
import Shared
import Testing
@testable import iOSApp

struct SponsorshipPurchaseLogicTests {
    private let ownerId = "00000000-0000-0000-0000-000000000051"
    private let ownerToken = UUID(uuidString: "00000000-0000-0000-0000-000000000051")!

    @Test("6商品をplan・購入mode・年額商品へ対応付ける")
    func mapsProductDefinitions() {
        #expect(
            SponsorshipProductID.allCases.map(\.plan) == [
                .silver, .silver, .gold, .gold, .platinum, .platinum,
            ])
        #expect(
            SponsorshipProductID.allCases.map(\.purchaseMode) == [
                .single, .annual, .single, .annual, .single, .annual,
            ])
        #expect(SponsorshipProductID.silverSingle.annualProductID == .silverAnnual)
        #expect(SponsorshipProductID.goldAnnual.annualProductID == .goldAnnual)
        #expect(SponsorshipProductID.platinumSingle.annualProductID == .platinumAnnual)
    }

    @Test("購入者のroleとappAccountTokenの組を検証する")
    func validatesPurchaserIdentity() {
        #expect(
            validateSponsorshipPurchaser(
                productID: .silverSingle, userRole: .guest, appAccountToken: ownerToken
            ) == .success(SponsorshipPurchaserIdentity(ownerId: nil, appAccountToken: ownerToken)))
        #expect(
            validateSponsorshipPurchaser(
                productID: .silverSingle, userRole: .advertiser(ownerId), appAccountToken: ownerToken
            ) == .failure(.guestRequired))
        #expect(
            validateSponsorshipPurchaser(
                productID: .goldSingle, userRole: .guest, appAccountToken: ownerToken
            ) == .failure(.advertiserRequired))
        #expect(
            validateSponsorshipPurchaser(
                productID: .goldSingle, userRole: .advertiser("invalid"), appAccountToken: ownerToken
            ) == .failure(.invalidAdvertiserID))
        #expect(
            validateSponsorshipPurchaser(
                productID: .platinumAnnual, userRole: .advertiser(ownerId), appAccountToken: ownerToken
            ) == .success(SponsorshipPurchaserIdentity(ownerId: ownerId, appAccountToken: ownerToken)))
        #expect(
            validateSponsorshipPurchaser(
                productID: .goldSingle, userRole: .advertiser(ownerId), appAccountToken: UUID()
            ) == .failure(.appAccountTokenMismatch))
    }

    @Test("取引をdraftと現在の認証主体に照らして所有判定する")
    func checksTransactionOwnership() {
        let draft = SponsorshipPurchaseDraft(
            festivalId: "festival", productId: .goldSingle, name: "Sponsor",
            ownerId: ownerId, appAccountToken: ownerToken, transactionId: "tx-1"
        )
        #expect(
            ownsSponsorshipTransaction(
                productID: .goldSingle, transactionToken: ownerToken, transactionId: "tx-1",
                draft: draft, userRole: .advertiser(ownerId)
            ))
        #expect(
            !ownsSponsorshipTransaction(
                productID: .goldSingle, transactionToken: ownerToken, transactionId: "tx-2",
                draft: draft, userRole: .advertiser(ownerId)
            ))
        #expect(
            !ownsSponsorshipTransaction(
                productID: .goldSingle, transactionToken: ownerToken, transactionId: "tx-1",
                draft: draft, userRole: .advertiser("00000000-0000-0000-0000-000000000052")
            ))
        #expect(
            !ownsSponsorshipTransaction(
                productID: .goldSingle, transactionToken: ownerToken, transactionId: "tx-1",
                draft: draft, userRole: .guest
            ))
        #expect(
            ownsSponsorshipTransaction(
                productID: .silverAnnual, transactionToken: UUID(), transactionId: "silver-tx",
                draft: nil, userRole: .guest
            ))
        #expect(
            ownsSponsorshipTransaction(
                productID: .goldAnnual, transactionToken: ownerToken, transactionId: "gold-tx",
                draft: nil, userRole: .advertiser(ownerId)
            ))
        #expect(
            !ownsSponsorshipTransaction(
                productID: .goldAnnual, transactionToken: UUID(), transactionId: "gold-tx",
                draft: nil, userRole: .advertiser(ownerId)
            ))
        #expect(
            !ownsSponsorshipTransaction(
                productID: nil, transactionToken: ownerToken, transactionId: "tx-1",
                draft: nil, userRole: .guest
            ))
        #expect(
            !ownsSponsorshipTransaction(
                productID: .goldAnnual, transactionToken: nil, transactionId: "tx-1",
                draft: nil, userRole: .advertiser(ownerId)
            ))
    }

    @Test("取引ID一致・同一購入者の商品draftだけを選び、重複は曖昧として返す")
    func matchesDraftsWithoutCrossingPurchaseIdentity() {
        let first = SponsorshipPurchaseDraft(
            festivalId: "festival-a", productId: .goldSingle, name: "A",
            ownerId: ownerId, appAccountToken: ownerToken, transactionId: "tx-1"
        )
        let otherProduct = SponsorshipPurchaseDraft(
            festivalId: "festival-b", productId: .goldAnnual, name: "B",
            ownerId: ownerId, appAccountToken: ownerToken, transactionId: nil
        )
        let duplicatePurchase = SponsorshipPurchaseDraft(
            festivalId: "festival-c", productId: .goldSingle, name: "C",
            ownerId: ownerId, appAccountToken: ownerToken, transactionId: "tx-2"
        )
        #expect(
            matchSponsorshipTransactionDraft(transactionId: "tx-1", drafts: [first, otherProduct]) == .unique(first))
        #expect(matchSponsorshipTransactionDraft(transactionId: "missing", drafts: [first]) == .none)
        #expect(matchSponsorshipTransactionDraft(transactionId: "tx-1", drafts: [first, first]) == .ambiguous)
        #expect(
            matchingSponsorshipPurchaseDrafts(
                productID: .goldAnnual, ownerId: ownerId, appAccountToken: ownerToken,
                drafts: [first, otherProduct]
            ) == [otherProduct])
        #expect(
            matchUnlinkedSponsorshipDraft(
                festivalId: "festival-b", productID: .goldAnnual, name: "B", ownerId: ownerId,
                appAccountToken: nil, drafts: [first, otherProduct]
            ) == .unique(otherProduct))
        #expect(
            matchUnlinkedSponsorshipDraft(
                festivalId: "missing", productID: .goldAnnual, name: "B", ownerId: ownerId,
                appAccountToken: nil, drafts: [first, otherProduct]
            ) == .none)
        #expect(
            matchUnlinkedSponsorshipDraft(
                festivalId: "festival", productID: .goldSingle, name: "Sponsor", ownerId: ownerId,
                appAccountToken: ownerToken,
                drafts: [
                    SponsorshipPurchaseDraft(
                        festivalId: "festival", productId: .goldSingle, name: "Sponsor",
                        ownerId: ownerId, appAccountToken: ownerToken, transactionId: nil
                    ),
                    SponsorshipPurchaseDraft(
                        festivalId: "festival", productId: .goldSingle, name: "Sponsor",
                        ownerId: ownerId, appAccountToken: ownerToken, transactionId: nil
                    ),
                ]
            ) == .ambiguous)
        #expect(
            selectSponsorshipPurchaseDraft(
                from: [first, otherProduct], unfinishedTransactionIDs: ["tx-1"]
            ) == .unique(first))
        #expect(
            selectSponsorshipPurchaseDraft(
                from: [first, duplicatePurchase], unfinishedTransactionIDs: []
            ) == .ambiguous)
        #expect(selectSponsorshipPurchaseDraft(from: [], unfinishedTransactionIDs: []) == .none)
        #expect(
            replacingSponsorshipPurchaseDraft(
                SponsorshipPurchaseDraft(
                    festivalId: "festival-a", productId: .goldSingle, name: "Updated",
                    ownerId: ownerId, appAccountToken: ownerToken, transactionId: "tx-1"
                ),
                in: [first, otherProduct]
            ) == [
                SponsorshipPurchaseDraft(
                    festivalId: "festival-a", productId: .goldSingle, name: "Updated",
                    ownerId: ownerId, appAccountToken: ownerToken, transactionId: "tx-1"
                ),
                otherProduct,
            ])
        let appended = SponsorshipPurchaseDraft(
            festivalId: "festival-d", productId: .platinumAnnual, name: "D",
            ownerId: ownerId, appAccountToken: ownerToken, transactionId: nil
        )
        #expect(replacingSponsorshipPurchaseDraft(appended, in: [first, otherProduct]).last == appended)
    }

    @Test("回復先を既知系列・draft・再入力・取消状態から決定する")
    func selectsRecoveryAction() {
        let transactionID = SponsorshipProductID.goldSingle.rawValue
        let draft = SponsorshipPurchaseDraft(
            festivalId: "draft-festival", productId: .goldSingle, name: "Draft name",
            ownerId: ownerId, appAccountToken: ownerToken, transactionId: nil
        )
        let role = UserRole.advertiser(ownerId)
        func select(
            token: UUID? = ownerToken,
            revoked: Bool = false,
            draft: SponsorshipPurchaseDraft? = nil,
            lookup: PurchaseLookupResponse? = nil
        ) -> SponsorshipRecoveryAction {
            selectSponsorshipRecoveryAction(
                productID: transactionID, transactionId: "tx", transactionToken: token,
                isRevoked: revoked, draft: draft, userRole: role, lookup: lookup
            )
        }

        #expect(select() == .lookup)
        #expect(select(token: nil) == .ignored)
        #expect(select(revoked: true) == .revoked)
        #expect(
            select(
                lookup: PurchaseLookupResponse(
                    festivalId: "festival", editionId: "edition", name: "Known", isClaimed: true
                )) == .alreadyClaimed)
        #expect(
            select(
                lookup: PurchaseLookupResponse(
                    festivalId: "festival", editionId: "edition", name: nil, isClaimed: false
                )) == .missingKnownName)
        #expect(
            select(
                draft: draft,
                lookup: PurchaseLookupResponse(
                    festivalId: nil, editionId: nil, name: nil, isClaimed: false
                )) == .claim(festivalId: "draft-festival", name: "Draft name"))
        #expect(
            select(
                lookup: PurchaseLookupResponse(
                    festivalId: nil, editionId: nil, name: nil, isClaimed: false
                )) == .requiresInput)
        #expect(
            select(
                lookup: PurchaseLookupResponse(
                    festivalId: "known-festival", editionId: "edition", name: "Known", isClaimed: false
                )) == .claim(festivalId: "known-festival", name: "Known"))
    }

    @Test("募集条件と既存資格を評価し、取消済みや失効済み年額契約は競合にしない")
    func evaluatesPurchaseEligibilityBoundaries() {
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(
            validateSponsorshipAvailability(
                productID: .goldSingle, editionId: "", platinumCount: 0
            ) == .missingEdition)
        #expect(
            validateSponsorshipAvailability(
                productID: .platinumSingle, editionId: "edition", platinumCount: 20
            ) == .platinumUnavailable)
        #expect(
            validateSponsorshipAvailability(
                productID: .platinumSingle, editionId: "edition", platinumCount: 19
            ) == nil)

        let grant = SponsorshipGrantSnapshot(festivalId: "festival", editionId: "edition", revokedAt: nil)
        let revokedGrant = SponsorshipGrantSnapshot(
            festivalId: "festival", editionId: "edition", revokedAt: .distantPast
        )
        #expect(evaluate(.goldSingle, grants: [grant], now: now) == .existingSponsorship)
        #expect(evaluate(.goldSingle, grants: [revokedGrant], now: now) == nil)
        #expect(
            evaluate(
                .goldSingle,
                grants: [SponsorshipGrantSnapshot(festivalId: "other", editionId: "edition", revokedAt: nil)],
                now: now
            ) == nil)
        #expect(
            evaluate(
                .silverSingle, entitlementEdition: "old-edition", now: now
            ) == .entitlementEditionChanged)
        #expect(evaluate(.silverSingle, now: now) == nil)
        #expect(
            evaluate(
                .silverSingle, entitlementEdition: "edition", entitlementPlan: .silver, now: now
            ) == .existingSponsorship)
        #expect(evaluate(.goldSingle, now: now) == nil)

        let activeElsewhere = SponsorshipAnnualContractSnapshot(
            productID: "sponsorship.gold.annual", festivalId: "other", expirationDate: now.addingTimeInterval(1),
            revocationDate: nil
        )
        let activeHere = SponsorshipAnnualContractSnapshot(
            productID: "sponsorship.gold.annual", festivalId: "festival", expirationDate: nil,
            revocationDate: nil
        )
        let unknown = SponsorshipAnnualContractSnapshot(
            productID: "sponsorship.gold.annual", festivalId: nil, expirationDate: nil, revocationDate: nil
        )
        let revoked = SponsorshipAnnualContractSnapshot(
            productID: "sponsorship.gold.annual", festivalId: "other", expirationDate: .distantFuture,
            revocationDate: now
        )
        let expired = SponsorshipAnnualContractSnapshot(
            productID: "sponsorship.gold.annual", festivalId: "other", expirationDate: now,
            revocationDate: nil
        )
        #expect(evaluate(.goldAnnual, contracts: [activeElsewhere], now: now) == .annualContractAtAnotherFestival)
        #expect(evaluate(.goldAnnual, contracts: [activeHere], now: now) == .annualContractAlreadyActive)
        #expect(evaluate(.goldAnnual, contracts: [unknown], now: now) == .unverifiedAnnualContract)
        #expect(evaluate(.goldAnnual, contracts: [revoked, expired], now: now) == nil)
        #expect(evaluate(.goldSingle, contracts: [activeElsewhere], now: now) == nil)
        #expect(
            isActiveSponsorshipAnnualContract(
                productID: "sponsorship.gold.annual", candidateProductID: "sponsorship.gold.annual",
                expirationDate: .distantFuture, revocationDate: now, now: now
            ) == false)
        #expect(
            isActiveSponsorshipAnnualContract(
                productID: "sponsorship.gold.annual", candidateProductID: "sponsorship.silver.annual",
                expirationDate: .distantFuture, revocationDate: nil, now: now
            ) == false)
        #expect(
            isActiveSponsorshipAnnualContract(
                productID: "sponsorship.gold.annual", candidateProductID: "sponsorship.gold.annual",
                expirationDate: nil, revocationDate: nil, now: now
            ))
    }

    private func evaluate(
        _ productID: SponsorshipProductID,
        grants: [SponsorshipGrantSnapshot] = [],
        entitlementEdition: Edition.ID? = "edition",
        entitlementPlan: SponsorshipPlan? = nil,
        contracts: [SponsorshipAnnualContractSnapshot] = [],
        now: Date
    ) -> SponsorshipPurchaseEligibilityFailure? {
        evaluateSponsorshipPurchaseEligibility(
            productID: productID, festivalId: "festival", editionId: "edition", platinumCount: 0,
            advertiserGrants: grants, silverEntitlementEditionId: entitlementEdition,
            silverEntitlementPlan: entitlementPlan, annualContracts: contracts, now: now
        )
    }
}
