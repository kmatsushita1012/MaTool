import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct SponsorshipTransactionRecoveryTests {
    @Test("未紐付けのSilver初回取引はdraftの祭典・掲載名で確定してからfinishする")
    func claimsUnboundInitialTransaction() async throws {
        let token = UUID()
        let transaction = transaction(productId: "sponsorship.silver.single", token: token)
        let draft = SponsorshipPurchaseDraft(
            festivalId: "draft-festival", productId: .silverSingle, name: "Sponsor",
            ownerId: nil, appAccountToken: token, transactionId: transaction.transactionId
        )
        let result = purchaseResult(plan: .silver)
        let storeKit = StoreKitClientSpy()
        let fetcher = SponsorshipDataFetcherSpy(
            claimResult: result, lookupResult: unclaimedLookup()
        )

        let recovery = try await withDependencies {
            $0.values = .testFixture
        } operation: {
            try await recoverSponsorshipTransaction(
                transaction, draft: draft, userRole: .guest,
                storeKitClient: storeKit, dataFetcher: fetcher
            )
        }

        #expect(recovery == .claimed(result))
        #expect(
            await fetcher.calls() == [
                .lookup(transaction.signedTransactionInfo),
                .claim("draft-festival", transaction.signedTransactionInfo, "Sponsor"),
            ])
        #expect(await storeKit.finishedTransactionIDs == [transaction.transactionId])
    }

    @Test("確定済み取引は元の結果を返し、再claimせずfinishする")
    func doesNotReclaimKnownTransaction() async throws {
        let transaction = transaction(productId: "sponsorship.gold.single", token: ownerToken)
        let lookup = PurchaseLookupResponse(
            festivalId: "original-festival", editionId: "edition-2025", name: "Original", isClaimed: true
        )
        let storeKit = StoreKitClientSpy()
        let fetcher = SponsorshipDataFetcherSpy(lookupResult: lookup)
        let recovery = try await recover(
            transaction, draft: nil, role: .advertiser(ownerToken.uuidString),
            storeKit: storeKit, fetcher: fetcher
        )

        #expect(recovery == .alreadyClaimed(lookup))
        #expect(await fetcher.calls() == [.lookup(transaction.signedTransactionInfo)])
        #expect(await storeKit.finishedTransactionIDs == [transaction.transactionId])
    }

    @Test("既知の年額系列更新は元の祭典と掲載名でclaimする")
    func claimsKnownSeriesRenewalAtOriginalFestival() async throws {
        let transaction = transaction(productId: "sponsorship.gold.annual", token: ownerToken)
        let lookup = PurchaseLookupResponse(
            festivalId: "original-festival", editionId: "edition-2025", name: "Original", isClaimed: false
        )
        let result = purchaseResult(plan: .gold)
        let storeKit = StoreKitClientSpy()
        let fetcher = SponsorshipDataFetcherSpy(claimResult: result, lookupResult: lookup)
        let recovery = try await recover(
            transaction, draft: nil, role: .advertiser(ownerToken.uuidString),
            storeKit: storeKit, fetcher: fetcher
        )

        #expect(recovery == .claimed(result))
        #expect(
            await fetcher.calls() == [
                .lookup(transaction.signedTransactionInfo),
                .claim("original-festival", transaction.signedTransactionInfo, "Original"),
            ])
        #expect(await storeKit.finishedTransactionIDs == [transaction.transactionId])
    }

    @Test("既知系列の掲載名が欠落した場合はdraftで別祭典へ付け替えない")
    func doesNotRelinkKnownSeriesWhenNameIsMissing() async {
        let transaction = transaction(productId: "sponsorship.gold.annual", token: ownerToken)
        let draft = SponsorshipPurchaseDraft(
            festivalId: "different-festival", productId: .goldAnnual, name: "Wrong sponsor",
            ownerId: ownerToken.uuidString, appAccountToken: ownerToken, transactionId: transaction.transactionId
        )
        let storeKit = StoreKitClientSpy()
        let fetcher = SponsorshipDataFetcherSpy(
            lookupResult: PurchaseLookupResponse(
                festivalId: "original-festival", editionId: "edition-2025", name: nil, isClaimed: false
            )
        )

        await #expect(throws: AppError.validation(.badRequest("既知の協賛系列に掲載名がありません。"))) {
            try await recover(
                transaction, draft: draft, role: .advertiser(ownerToken.uuidString),
                storeKit: storeKit, fetcher: fetcher
            )
        }
        #expect(await fetcher.calls() == [.lookup(transaction.signedTransactionInfo)])
        #expect(await storeKit.finishedTransactionIDs.isEmpty)
    }

    @Test("初回取引のdraftがない場合は再入力を求め、claimもfinishもしない")
    func requiresInputForUnboundInitialTransactionWithoutDraft() async throws {
        let transaction = transaction(productId: "sponsorship.silver.annual", token: UUID())
        let storeKit = StoreKitClientSpy()
        let fetcher = SponsorshipDataFetcherSpy(lookupResult: unclaimedLookup())
        let recovery = try await recover(
            transaction, draft: nil, role: .guest, storeKit: storeKit, fetcher: fetcher
        )

        #expect(
            recovery
                == .requiresInput(
                    transactionId: transaction.transactionId, productId: .silverAnnual
                ))
        #expect(await fetcher.calls() == [.lookup(transaction.signedTransactionInfo)])
        #expect(await storeKit.finishedTransactionIDs.isEmpty)
    }

    @Test("別広告主のToken・Silver商品の広告主復元・Gold商品のguest復元を拒否する")
    func rejectsDifferentPurchaseSubjects() async throws {
        let advertiserDraft = SponsorshipPurchaseDraft(
            festivalId: "festival", productId: .goldSingle, name: "Sponsor",
            ownerId: ownerToken.uuidString, appAccountToken: ownerToken, transactionId: "tx"
        )
        let cases: [(StoreKitTransactionInfo, SponsorshipPurchaseDraft?, UserRole)] = [
            (
                transaction(productId: "sponsorship.gold.single", token: otherOwnerToken), advertiserDraft,
                .advertiser(ownerToken.uuidString)
            ),
            (
                transaction(productId: "sponsorship.silver.single", token: ownerToken), nil,
                .advertiser(ownerToken.uuidString)
            ),
            (transaction(productId: "sponsorship.gold.single", token: ownerToken), nil, .guest),
        ]

        for (transaction, draft, role) in cases {
            let storeKit = StoreKitClientSpy()
            let fetcher = SponsorshipDataFetcherSpy()
            let recovery = try await recover(
                transaction, draft: draft, role: role, storeKit: storeKit, fetcher: fetcher
            )
            #expect(recovery == .ignored)
            #expect(await fetcher.calls().isEmpty)
            #expect(await storeKit.finishedTransactionIDs.isEmpty)
        }
    }

    @Test("返金済み取引は未紐付け扱いにせず照会も行わない")
    func skipsRevokedTransaction() async throws {
        let transaction = StoreKitTransactionInfo(
            transactionId: "refunded", signedTransactionInfo: "signed", appAccountToken: ownerToken,
            productId: "sponsorship.gold.single", revocationDate: .distantPast
        )
        let storeKit = StoreKitClientSpy()
        let fetcher = SponsorshipDataFetcherSpy()
        let recovery = try await recover(
            transaction, draft: nil, role: .advertiser(ownerToken.uuidString),
            storeKit: storeKit, fetcher: fetcher
        )

        #expect(recovery == .revoked(transactionId: "refunded"))
        #expect(await fetcher.calls().isEmpty)
        #expect(await storeKit.finishedTransactionIDs.isEmpty)
    }

    @Test("lookup通信失敗は未紐付けに変換せず取引をfinishしない")
    func preservesLookupFailure() async {
        let transaction = transaction(productId: "sponsorship.gold.single", token: ownerToken)
        let storeKit = StoreKitClientSpy()
        let fetcher = SponsorshipDataFetcherSpy(failure: .be(.network("offline")))

        await #expect(throws: AppError.be(.network("offline"))) {
            try await recover(
                transaction, draft: nil, role: .advertiser(ownerToken.uuidString),
                storeKit: storeKit, fetcher: fetcher
            )
        }
        #expect(await storeKit.finishedTransactionIDs.isEmpty)
    }

    private func recover(
        _ transaction: StoreKitTransactionInfo,
        draft: SponsorshipPurchaseDraft?,
        role: UserRole,
        storeKit: StoreKitClientSpy,
        fetcher: SponsorshipDataFetcherSpy
    ) async throws -> SponsorshipTransactionRecoveryResult {
        try await withDependencies {
            $0.values = .testFixture
        } operation: {
            try await recoverSponsorshipTransaction(
                transaction, draft: draft, userRole: role,
                storeKitClient: storeKit, dataFetcher: fetcher
            )
        }
    }
}

private let ownerToken = UUID(uuidString: "00000000-0000-0000-0000-000000000041")!
private let otherOwnerToken = UUID(uuidString: "00000000-0000-0000-0000-000000000042")!

private func transaction(productId: String, token: UUID) -> StoreKitTransactionInfo {
    StoreKitTransactionInfo(
        transactionId: "tx-\(productId)", signedTransactionInfo: "jws-\(productId)",
        appAccountToken: token, originalTransactionId: "original-\(productId)", productId: productId
    )
}

private func unclaimedLookup() -> PurchaseLookupResponse {
    PurchaseLookupResponse(festivalId: nil, editionId: nil, name: nil, isClaimed: false)
}

private func purchaseResult(plan: SponsorshipPlan) -> PurchaseResult {
    PurchaseResult(
        transactionId: "tx",
        sponsorship: Sponsorship(
            id: "sponsorship", editionId: "edition", ownerId: plan == .silver ? nil : ownerToken.uuidString,
            name: "Sponsor", plan: plan, grantedAt: .distantPast
        ))
}
