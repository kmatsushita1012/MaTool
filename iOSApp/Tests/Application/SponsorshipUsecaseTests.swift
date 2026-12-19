import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct SponsorshipUsecaseTests {
    @Test("資格確認には失効していないSilver取引の署名情報だけを送る")
    func fetchesCurrentEntitlementWithVerifiedSilverTransactions() async throws {
        let silver = StoreKitTransactionInfo(
            transactionId: "silver",
            signedTransactionInfo: "silver-jws",
            appAccountToken: nil,
            productId: SponsorshipProductID.silverSingle.rawValue
        )
        let revokedSilver = StoreKitTransactionInfo(
            transactionId: "revoked",
            signedTransactionInfo: "revoked-jws",
            appAccountToken: nil,
            productId: SponsorshipProductID.silverAnnual.rawValue,
            revocationDate: Date()
        )
        let gold = StoreKitTransactionInfo(
            transactionId: "gold",
            signedTransactionInfo: "gold-jws",
            appAccountToken: nil,
            productId: SponsorshipProductID.goldSingle.rawValue
        )
        let fetcher = SponsorshipDataFetcherSpy(
            entitlement: SponsorshipEntitlementResponse(editionId: "edition", plan: .silver)
        )
        let storeKit = StoreKitClientSpy(allTransactionHistory: [silver, revokedSilver, gold])

        let response = try await withDependencies {
            $0[StoreKitClientKey.self] = storeKit
            $0[SponsorshipDataFetcherKey.self] = fetcher
        } operation: {
            try await SponsorshipUsecase().fetchCurrentEntitlement(festivalId: "festival")
        }

        #expect(response == SponsorshipEntitlementResponse(editionId: "edition", plan: .silver))
        #expect(await fetcher.calls() == [.entitlement("festival", ["silver-jws"])])
    }

    @Test("年額契約確認は有効な年額取引だけを祭典へ対応付ける")
    func loadsActiveAnnualContractsForEachPlan() async throws {
        let now = Date()
        let gold = StoreKitTransactionInfo(
            transactionId: "gold",
            signedTransactionInfo: "gold-jws",
            appAccountToken: nil,
            productId: SponsorshipProductID.goldAnnual.rawValue,
            expirationDate: now.addingTimeInterval(3_600)
        )
        let platinum = StoreKitTransactionInfo(
            transactionId: "platinum",
            signedTransactionInfo: "platinum-jws",
            appAccountToken: nil,
            productId: SponsorshipProductID.platinumAnnual.rawValue,
            expirationDate: now.addingTimeInterval(3_600)
        )
        let expired = StoreKitTransactionInfo(
            transactionId: "expired",
            signedTransactionInfo: "expired-jws",
            appAccountToken: nil,
            productId: SponsorshipProductID.goldAnnual.rawValue,
            expirationDate: now.addingTimeInterval(-3_600)
        )
        let revoked = StoreKitTransactionInfo(
            transactionId: "revoked",
            signedTransactionInfo: "revoked-jws",
            appAccountToken: nil,
            productId: SponsorshipProductID.goldAnnual.rawValue,
            expirationDate: now.addingTimeInterval(3_600),
            revocationDate: now
        )
        let single = StoreKitTransactionInfo(
            transactionId: "single",
            signedTransactionInfo: "single-jws",
            appAccountToken: nil,
            productId: SponsorshipProductID.goldSingle.rawValue
        )
        let fetcher = SponsorshipDataFetcherSpy(
            lookupResultsBySignedTransactionInfo: [
                "gold-jws": PurchaseLookupResponse(
                    festivalId: "festival-gold", editionId: "edition", name: "Gold", isClaimed: true
                ),
                "platinum-jws": PurchaseLookupResponse(
                    festivalId: "festival-platinum", editionId: "edition", name: "Platinum", isClaimed: true
                )
            ]
        )
        let storeKit = StoreKitClientSpy(allTransactionHistory: [gold, platinum, expired, revoked, single])
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher)

        let contracts = try await usecase.loadActiveAnnualContracts()

        #expect(
            contracts == [
                SponsorshipAnnualContractSnapshot(
                    productID: SponsorshipProductID.goldAnnual.rawValue,
                    festivalId: "festival-gold",
                    expirationDate: gold.expirationDate,
                    revocationDate: nil
                ),
                SponsorshipAnnualContractSnapshot(
                    productID: SponsorshipProductID.platinumAnnual.rawValue,
                    festivalId: "festival-platinum",
                    expirationDate: platinum.expirationDate,
                    revocationDate: nil
                )
            ]
        )
        #expect(await fetcher.calls() == [.lookup("gold-jws"), .lookup("platinum-jws")])
    }

    @Test("公開協賛一覧キャッシュの保存・取得・破棄はUserDefaultsClientを使う")
    func publicSponsorshipCreditsCacheUsesUserDefaultsClient() async throws {
        let response = SponsorshipCreditsResponse(
            festivalId: "festival",
            editionId: "edition-2026",
            credits: [PublicSponsorshipCredit(id: "credit", name: "協賛者", plan: .gold)]
        )
        let defaults = SponsorshipDefaultsSpy()
        let fetcher = SponsorshipDataFetcherSpy()
        let usecase = makeUsecase(storeKit: StoreKitClientSpy(), fetcher: fetcher, defaults: defaults)
        #expect(try await usecase.loadPublicSponsorshipsCache(festivalId: "festival") == nil)
        try await usecase.savePublicSponsorshipsCache(response)
        #expect(try await usecase.loadPublicSponsorshipsCache(festivalId: "festival") == response)
        await usecase.deletePublicSponsorshipsCache(festivalId: "festival", editionId: "edition-2026")

        #expect(try await usecase.loadPublicSponsorshipsCache(festivalId: "festival") == nil)
        #expect(await fetcher.calls().isEmpty)
    }

    @Test("並行購入を直列化し、同一Token・商品を二重購入せず他商品のdraftも保持する")
    func serializesConcurrentPurchasesAndPreservesDrafts() async throws {
        let gate = FirstCallGate()
        let availability = SponsorshipAvailabilityResponse(editionId: "edition", platinumCount: 0)
        let fetcher = SponsorshipDataFetcherSpy(
            availability: availability,
            advertiserSponsorships: [],
            availabilityProvider: { _ in
                await gate.pauseFirstCall()
                return availability
            }
        )
        let storeKit = StoreKitClientSpy(purchaseOutcome: .pending)
        let defaults = SponsorshipDefaultsSpy()
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)
        let secondUsecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)
        let taskStarts = TaskStartCounter()

        let first = Task {
            try await usecase.purchase(
                festivalId: "festival-a", productId: .goldSingle, name: "Sponsor A",
                userRole: .advertiser(ownerID.uuidString)
            )
        }
        await gate.waitUntilPaused()

        let duplicate = Task {
            await taskStarts.signal()
            return try await secondUsecase.purchase(
                festivalId: "festival-b", productId: .goldSingle, name: "Sponsor B",
                userRole: .advertiser(ownerID.uuidString)
            )
        }
        let otherProduct = Task {
            await taskStarts.signal()
            return try await usecase.purchase(
                festivalId: "festival-c", productId: .goldAnnual, name: "Annual sponsor",
                userRole: .advertiser(ownerID.uuidString)
            )
        }
        await taskStarts.waitFor(2)
        await Task.yield()
        #expect(
            await fetcher.calls().filter {
                if case .availability = $0 { true } else { false }
            }.count == 1)

        await gate.release()
        let firstOutcome = try await first.value
        let duplicateOutcome = try await duplicate.value
        let otherProductOutcome = try await otherProduct.value

        #expect(firstOutcome == .pending)
        #expect(duplicateOutcome == .recoveryRequired(transactionId: nil))
        #expect(otherProductOutcome == .pending)
        let purchases = await storeKit.purchases
        #expect(purchases.filter { $0.0 == SponsorshipProductID.goldSingle.rawValue }.count == 1)
        #expect(purchases.filter { $0.0 == SponsorshipProductID.goldAnnual.rawValue }.count == 1)
        let drafts = try loadDrafts(from: defaults)
        #expect(drafts.count == 2)
        #expect(Set(drafts.map(\.productId)) == [.goldSingle, .goldAnnual])
        #expect(Set(drafts.map(\.festivalId)) == ["festival-a", "festival-c"])
    }

    @Test("取引回復成功後はdraftが解消され、次回購入を開始できる")
    func successfulRecoveryAllowsNextPurchase() async throws {
        let token = ownerID
        let pending = StoreKitTransactionInfo(
            transactionId: "pending-tx", signedTransactionInfo: "pending-jws",
            appAccountToken: token, productId: SponsorshipProductID.goldSingle.rawValue
        )
        let draft = SponsorshipPurchaseDraft(
            festivalId: "festival", productId: .goldSingle, name: "Sponsor",
            ownerId: token.uuidString, appAccountToken: token, transactionId: nil
        )
        let defaults = SponsorshipDefaultsSpy()
        try saveDrafts([draft], to: defaults)
        let storeKit = StoreKitClientSpy(
            transactions: [pending], allTransactionHistory: [pending]
        )
        let fetcher = readyFetcher(resultPlan: .gold)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)

        #expect(
            try await usecase.recoverPurchase(
                transactionId: "pending-tx", festivalId: "festival", name: "Sponsor",
                userRole: .advertiser(token.uuidString)
            ) == .completed(purchaseResult(plan: .gold)))
        #expect(try loadDrafts(from: defaults).isEmpty)

        #expect(
            try await usecase.purchase(
                festivalId: "next-festival", productId: .goldSingle, name: "Next sponsor",
                userRole: .advertiser(token.uuidString)
            ) == .cancelled)
        #expect(await storeKit.purchases.count == 1)
        #expect(try loadDrafts(from: defaults).isEmpty)
    }

    @Test("承認待ちdraftの解消操作は再購入を許可せず、遅延承認後に回復する")
    func pendingDraftRemainsUntilDelayedApprovalIsRecovered() async throws {
        let storeKit = StoreKitClientSpy(purchaseOutcome: .pending)
        let defaults = SponsorshipDefaultsSpy()
        let usecase = makeUsecase(storeKit: storeKit, fetcher: readyFetcher(resultPlan: .gold), defaults: defaults)
        let role = UserRole.advertiser(ownerID.uuidString)
        #expect(
            try await usecase.purchase(festivalId: "festival", productId: .goldSingle, name: "Sponsor", userRole: role)
                == .pending)
        let savedDraft = try #require(loadDrafts(from: defaults).first)
        #expect(
            try await usecase.resolveUnlinkedPurchaseDraft(
                festivalId: "festival", productId: .goldSingle, name: "Sponsor", userRole: role) == .pendingOrUnknown)
        #expect(try loadDrafts(from: defaults) == [savedDraft])
        #expect(
            try await usecase.purchase(festivalId: "festival", productId: .goldSingle, name: "Sponsor", userRole: role)
                == .recoveryRequired(transactionId: nil))
        #expect(await storeKit.purchases.count == 1)
        let approved = StoreKitTransactionInfo(
            transactionId: "approved", signedTransactionInfo: "approved-jws", appAccountToken: ownerID,
            productId: SponsorshipProductID.goldSingle.rawValue)
        await storeKit.addUnfinishedTransaction(approved)
        #expect(
            try await usecase.resolveUnlinkedPurchaseDraft(
                festivalId: "festival", productId: .goldSingle, name: "Sponsor", userRole: role)
                == .unfinishedTransactions(["approved"]))
        #expect(
            try await usecase.recoverPurchase(
                transactionId: "approved", festivalId: "festival", name: "Sponsor", userRole: role)
                == .completed(purchaseResult(plan: .gold)))
        #expect(try loadDrafts(from: defaults).isEmpty)
        #expect(await storeKit.finishedTransactionIDs == ["approved"])
    }

    @Test("既知取引と既知系列の明示復元は同一条件のpending draftを保持する", arguments: [true, false])
    func knownRecoveryPreservesUnlinkedDraft(isClaimed: Bool) async throws {
        let draft = SponsorshipPurchaseDraft(
            festivalId: "festival", productId: .goldSingle, name: "Sponsor", ownerId: ownerID.uuidString,
            appAccountToken: ownerID, transactionId: nil)
        let historical = StoreKitTransactionInfo(
            transactionId: "historical", signedTransactionInfo: "historical-jws", appAccountToken: ownerID,
            productId: SponsorshipProductID.goldSingle.rawValue)
        let storeKit = StoreKitClientSpy(transactions: [historical])
        let lookup = PurchaseLookupResponse(
            festivalId: "festival", editionId: "previous-edition", name: "Sponsor", isClaimed: isClaimed)
        let fetcher = SponsorshipDataFetcherSpy(claimResult: purchaseResult(plan: .gold), lookupResult: lookup)
        let defaults = SponsorshipDefaultsSpy()
        try saveDrafts([draft], to: defaults)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)
        let result = try await usecase.recoverPurchase(
            transactionId: "historical", festivalId: "festival", name: "Sponsor",
            userRole: .advertiser(ownerID.uuidString))
        if isClaimed {
            #expect(result == .alreadyClaimed(lookup))
        } else {
            #expect(result == .completed(purchaseResult(plan: .gold)))
        }
        #expect(try loadDrafts(from: defaults) == [draft])
        #expect(await storeKit.finishedTransactionIDs == ["historical"])
    }

    @Test("未完了取引がある未紐付けdraftは明示解消で削除せず回復を優先する")
    func unlinkedDraftResolutionPrioritizesUnfinishedTransactions() async throws {
        let transaction = StoreKitTransactionInfo(
            transactionId: "unfinished-tx", signedTransactionInfo: "unfinished-jws",
            appAccountToken: ownerID, productId: SponsorshipProductID.goldSingle.rawValue
        )
        let draft = SponsorshipPurchaseDraft(
            festivalId: "festival", productId: .goldSingle, name: "Sponsor",
            ownerId: ownerID.uuidString, appAccountToken: ownerID, transactionId: nil
        )
        let defaults = SponsorshipDefaultsSpy()
        try saveDrafts([draft], to: defaults)
        let storeKit = StoreKitClientSpy(transactions: [transaction])
        let usecase = makeUsecase(storeKit: storeKit, fetcher: readyFetcher(resultPlan: .gold), defaults: defaults)

        #expect(
            try await usecase.resolveUnlinkedPurchaseDraft(
                festivalId: "festival", productId: .goldSingle, name: "Sponsor",
                userRole: .advertiser(ownerID.uuidString)
            ) == .unfinishedTransactions(["unfinished-tx"]))
        #expect(try loadDrafts(from: defaults) == [draft])
        #expect(await storeKit.finishedTransactionIDs.isEmpty)
        #expect(await storeKit.purchases.isEmpty)
    }

    @Test("共通商品カタログと公開・広告主一覧取得を既存Usecase契約で提供する")
    func loadsCommonSponsorshipDataContracts() async throws {
        let storeProducts = SponsorshipProductID.allCases.map { productID in
            let isAnnual = productID.rawValue.hasSuffix(".annual")
            let plan = productID.rawValue.split(separator: ".")[1]
            return StoreKitSponsorshipProduct(
                id: productID.rawValue,
                displayName: productID.rawValue,
                displayPrice: "¥1,000",
                kind: isAnnual ? .autoRenewableSubscription : .nonRenewingSubscription,
                subscriptionPeriod: isAnnual ? SubscriptionPeriod(value: 1, unit: .year) : nil,
                subscriptionGroupID: isAnnual ? "\(plan)-group" : nil
            )
        }
        let publicSponsorships = SponsorshipCreditsResponse(
            festivalId: "festival", editionId: "edition", credits: []
        )
        let storeKit = StoreKitClientSpy(sponsorshipProducts: storeProducts)
        let fetcher = SponsorshipDataFetcherSpy(publicSponsorships: publicSponsorships)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher)

        #expect(try await usecase.loadProducts().count == 6)
        #expect(try await usecase.loadPublicSponsorships(festivalId: "festival") == publicSponsorships)
        #expect(try await usecase.loadAdvertiserSponsorships().isEmpty)
        #expect(try await usecase.loadAdvertiserPurchases().isEmpty)
        #expect(
            await fetcher.calls() == [
                .publicSponsorships("festival"), .advertiserSponsorships, .advertiserPurchases
            ])
    }

    @Test("Silverゲスト購入は購入UUIDを使い、確定成功後だけfinishする")
    func guestSilverPurchaseClaimsAndFinishes() async throws {
        let storeKit = StoreKitClientSpy(purchaseOutcomeProvider: { productId, token in
            .purchased(transaction(productId: productId, token: token))
        })
        let fetcher = readyFetcher(resultPlan: .silver)
        let defaults = SponsorshipDefaultsSpy()
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)

        let result = try await usecase.purchase(
            festivalId: "festival", productId: .silverSingle, name: "  Silver sponsor  ", userRole: .guest
        )

        guard case .completed(let purchase) = result else {
            Issue.record("購入確定結果が返りませんでした")
            return
        }
        #expect(purchase.sponsorship?.plan == .silver)
        #expect(purchase.sponsorship?.name == "Silver sponsor")
        let purchaseCall = try #require(await storeKit.purchases.first)
        #expect(purchaseCall.0 == "sponsorship.silver.single")
        let transaction = try #require(await storeKit.finishedTransactionIDs.first)
        #expect(transaction == "purchase-tx")
        #expect(await fetcher.calls().contains(.claim("festival", "purchase-jws", "Silver sponsor")))
        #expect(try loadDrafts(from: defaults).isEmpty)
    }

    @Test("広告主Gold購入のappAccountTokenはCognito sub UUIDと一致する")
    func advertiserGoldPurchaseUsesOwnerUUID() async throws {
        let storeKit = StoreKitClientSpy(purchaseOutcomeProvider: { productId, token in
            .purchased(transaction(productId: productId, token: token))
        })
        let fetcher = readyFetcher(resultPlan: .gold)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher)
        let role = UserRole.advertiser(ownerID.uuidString)

        let result = try await usecase.purchase(
            festivalId: "festival", productId: .goldSingle, name: "Gold", userRole: role
        )

        #expect(result == .completed(purchaseResult(plan: .gold)))
        #expect(await storeKit.purchases.first?.1 == ownerID)
        #expect(await fetcher.calls().contains(.claim("festival", "purchase-jws", "Gold")))
        #expect(await storeKit.finishedTransactionIDs == ["purchase-tx"])
    }

    @Test("Silverを広告主として、Goldをguestとして購入できない")
    func rejectsRolePlanMismatch() async {
        let storeKit = StoreKitClientSpy()
        let fetcher = readyFetcher(resultPlan: .silver)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher)

        await #expect(throws: AppError.auth(.forbidden("Silver購入はゲストとして開始してください。"))) {
            try await usecase.purchase(
                festivalId: "festival", productId: .silverSingle, name: "Silver",
                userRole: .advertiser(ownerID.uuidString)
            )
        }
        await #expect(throws: AppError.auth(.unauthorized("広告主としてログインしてください。"))) {
            try await usecase.purchase(
                festivalId: "festival", productId: .goldSingle, name: "Gold", userRole: .guest
            )
        }
        #expect(await storeKit.purchases.isEmpty)
        #expect(await fetcher.calls().isEmpty)
    }

    @Test("不正な広告主UUID・商品ID・空の掲載名をStoreKit呼び出し前に拒否する")
    func validatesIdentityProductAndName() async {
        let storeKit = StoreKitClientSpy()
        let fetcher = readyFetcher(resultPlan: .gold)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher)

        await #expect(throws: AppError.validation(.badRequest("広告主IDを購入Tokenに変換できません。"))) {
            try await usecase.purchase(
                festivalId: "festival", productId: .goldSingle, name: "Gold",
                userRole: .advertiser("not-a-uuid")
            )
        }
        await #expect(throws: AppError.validation(.badRequest("協賛名を入力してください。"))) {
            try await usecase.purchase(
                festivalId: "festival", productId: .silverSingle, name: "  ", userRole: .guest
            )
        }
        await #expect(throws: AppError.validation(.badRequest("協賛名を入力してください。"))) {
            try await usecase.recoverPurchase(
                transactionId: "purchase-tx", festivalId: "festival", name: "  ", userRole: .guest
            )
        }
        #expect(await storeKit.purchases.isEmpty)
        #expect(await fetcher.calls().isEmpty)
    }

    @Test("年度未設定・Platinum満枠・既存年度資格では購入を開始しない")
    func enforcesEditionAvailabilityAndExistingEntitlement() async {
        let storeKit = StoreKitClientSpy()
        let missingEdition = SponsorshipDataFetcherSpy(
            availability: SponsorshipAvailabilityResponse(editionId: "", platinumCount: 0)
        )
        let missingEditionUsecase = makeUsecase(storeKit: storeKit, fetcher: missingEdition)
        await #expect(throws: AppError.be(.notFound("対象年度が設定されていません。"))) {
            try await missingEditionUsecase.purchase(
                festivalId: "festival", productId: .goldSingle, name: "Gold",
                userRole: .advertiser(ownerID.uuidString)
            )
        }

        let capped = SponsorshipDataFetcherSpy(
            availability: SponsorshipAvailabilityResponse(editionId: "edition", platinumCount: 20)
        )
        let cappedUsecase = makeUsecase(storeKit: storeKit, fetcher: capped)
        await #expect(throws: AppError.be(.conflict("Platinumの募集を停止しています。"))) {
            try await cappedUsecase.purchase(
                festivalId: "festival", productId: .platinumSingle, name: "Platinum",
                userRole: .advertiser(ownerID.uuidString)
            )
        }

        let existing = AdvertiserSponsorship(
            festivalId: "festival",
            sponsorship: Sponsorship(
                id: "existing", editionId: "edition", ownerId: ownerID.uuidString,
                name: "Already", plan: .gold, grantedAt: .distantPast
            )
        )
        let existingFetcher = SponsorshipDataFetcherSpy(
            availability: SponsorshipAvailabilityResponse(editionId: "edition", platinumCount: 0),
            advertiserSponsorships: [existing]
        )
        let existingUsecase = makeUsecase(storeKit: storeKit, fetcher: existingFetcher)
        await #expect(throws: AppError.be(.conflict("この祭典では既に協賛資格があります。"))) {
            try await existingUsecase.purchase(
                festivalId: "festival", productId: .goldSingle, name: "Gold",
                userRole: .advertiser(ownerID.uuidString)
            )
        }
        #expect(await storeKit.purchases.isEmpty)
    }

    @Test("同じ年額プランの他祭典契約中は追加契約を止め、当年度購入を案内できる")
    func blocksAnnualContractAtAnotherFestival() async {
        let active = StoreKitTransactionInfo(
            transactionId: "annual-tx", signedTransactionInfo: "annual-jws", appAccountToken: ownerID,
            productId: "sponsorship.gold.annual", expirationDate: .distantFuture
        )
        let storeKit = StoreKitClientSpy(allTransactionHistory: [active])
        let fetcher = SponsorshipDataFetcherSpy(
            availability: SponsorshipAvailabilityResponse(editionId: "edition", platinumCount: 0),
            lookupResult: PurchaseLookupResponse(
                festivalId: "another-festival", editionId: "edition", name: "Current", isClaimed: true
            )
        )
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher)

        await #expect(throws: AppError.be(.conflict("同一プランの年額契約は別の祭典で有効です。当年度購入を選択してください。"))) {
            try await usecase.purchase(
                festivalId: "festival", productId: .goldAnnual, name: "Gold",
                userRole: .advertiser(ownerID.uuidString)
            )
        }
        #expect(await storeKit.purchases.isEmpty)
        #expect(await fetcher.calls().contains(.lookup("annual-jws")))
    }

    @Test("期限が未来でも返金・取消済みの年額契約は購入競合にしない")
    func ignoresRevokedAnnualContractEvenWhenExpirationIsFuture() async throws {
        let revoked = StoreKitTransactionInfo(
            transactionId: "revoked-annual-tx", signedTransactionInfo: "revoked-annual-jws",
            appAccountToken: ownerID, productId: "sponsorship.gold.annual",
            expirationDate: .distantFuture, revocationDate: .distantPast
        )
        let storeKit = StoreKitClientSpy(purchaseOutcome: .pending, allTransactionHistory: [revoked])
        let fetcher = readyFetcher(resultPlan: .gold)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher)

        let outcome = try await usecase.purchase(
            festivalId: "festival", productId: .goldAnnual, name: "Gold",
            userRole: .advertiser(ownerID.uuidString)
        )

        #expect(outcome == .pending)
        let purchaseCalls = await storeKit.purchases
        #expect(purchaseCalls.count == 1)
        #expect(purchaseCalls.first?.0 == "sponsorship.gold.annual")
        let fetcherCalls = await fetcher.calls()
        #expect(!fetcherCalls.contains(.lookup("revoked-annual-jws")))
    }

    @Test("取消はdraftを削除し、pendingはdraftを保存して二重購入を回復へ誘導する")
    func distinguishesCancelledAndPendingAndPreventsDuplicatePurchase() async throws {
        let cancelledDefaults = SponsorshipDefaultsSpy()
        let cancelledStoreKit = StoreKitClientSpy(purchaseOutcome: .cancelled)
        let cancelledUsecase = makeUsecase(
            storeKit: cancelledStoreKit, fetcher: readyFetcher(resultPlan: .silver), defaults: cancelledDefaults
        )
        #expect(
            try await cancelledUsecase.purchase(
                festivalId: "festival", productId: .silverSingle, name: "Silver", userRole: .guest
            ) == .cancelled)
        #expect(try loadDrafts(from: cancelledDefaults).isEmpty)

        let defaults = SponsorshipDefaultsSpy()
        let storeKit = StoreKitClientSpy(purchaseOutcome: .pending)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: readyFetcher(resultPlan: .silver), defaults: defaults)
        #expect(
            try await usecase.purchase(
                festivalId: "festival", productId: .silverSingle, name: "Silver", userRole: .guest
            ) == .pending)
        let saved = try loadDrafts(from: defaults)
        #expect(saved.count == 1)
        #expect(saved[0].festivalId == "festival")
        #expect(saved[0].ownerId == nil)
        #expect(saved[0].transactionId == nil)

        #expect(
            try await usecase.purchase(
                festivalId: "another-festival", productId: .silverSingle, name: "Different", userRole: .guest
            ) == .recoveryRequired(transactionId: nil))
        #expect(await storeKit.purchases.count == 1)
        #expect(try loadDrafts(from: defaults) == saved)
    }

    @Test("同じ広告主Token・商品に未完了draftがあれば別祭典からの再購入も回復へ誘導する")
    func preventsDuplicateAdvertiserPurchaseAcrossFestivals() async throws {
        let defaults = SponsorshipDefaultsSpy()
        let storeKit = StoreKitClientSpy(purchaseOutcome: .pending)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: readyFetcher(resultPlan: .gold), defaults: defaults)
        let role = UserRole.advertiser(ownerID.uuidString)

        #expect(
            try await usecase.purchase(
                festivalId: "festival-a", productId: .goldSingle, name: "Gold", userRole: role
            ) == .pending)
        #expect(
            try await usecase.purchase(
                festivalId: "festival-b", productId: .goldSingle, name: "Other", userRole: role
            ) == .recoveryRequired(transactionId: nil))

        #expect(await storeKit.purchases.count == 1)
        #expect(try loadDrafts(from: defaults).map(\.festivalId) == ["festival-a"])
    }

    @Test("端末draftがなくても同一Token・商品に未完了取引があれば再購入せず回復する")
    func preventsDuplicatePurchaseForUnfinishedStoreKitTransaction() async throws {
        let unfinished = transaction(productId: "sponsorship.silver.single", token: UUID())
        let defaults = SponsorshipDefaultsSpy()
        let storeKit = StoreKitClientSpy(transactions: [unfinished])
        let fetcher = readyFetcher(resultPlan: .silver)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)

        let outcome = try await usecase.purchase(
            festivalId: "another-festival",
            productId: .silverSingle,
            name: "Silver",
            userRole: .guest
        )

        #expect(outcome == .requiresInput(transactionId: unfinished.transactionId, productId: .silverSingle))
        #expect(await storeKit.purchases.isEmpty)
        #expect(await fetcher.calls() == [.lookup(unfinished.signedTransactionInfo)])
        #expect(await storeKit.finishedTransactionIDs.isEmpty)
        #expect(try loadDrafts(from: defaults).isEmpty)
    }

    @Test("承認待ちSilverは再購入せず、取引IDと入力確認後に同じdraftを回復する")
    func recoversApprovedPendingPurchaseAfterExplicitInput() async throws {
        let defaults = SponsorshipDefaultsSpy()
        let storeKit = StoreKitClientSpy(purchaseOutcome: .pending)
        let fetcher = readyFetcher(resultPlan: .silver)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)

        #expect(
            try await usecase.purchase(
                festivalId: "festival", productId: .silverSingle, name: "Silver", userRole: .guest
            ) == .pending)
        let pendingDraft = try #require(try loadDrafts(from: defaults).first)
        await storeKit.addUnfinishedTransaction(
            transaction(
                productId: pendingDraft.productId.rawValue, token: pendingDraft.appAccountToken
            ))

        let outcome = try await usecase.purchase(
            festivalId: "another-festival", productId: pendingDraft.productId, name: "Changed", userRole: .guest
        )

        #expect(outcome == .requiresInput(transactionId: "purchase-tx", productId: .silverSingle))
        #expect(try loadDrafts(from: defaults) == [pendingDraft])
        #expect(await storeKit.purchases.count == 1)
        #expect(await storeKit.finishedTransactionIDs.isEmpty)

        let recovered = try await usecase.recoverPurchase(
            transactionId: "purchase-tx",
            festivalId: pendingDraft.festivalId,
            name: pendingDraft.name,
            userRole: .guest
        )

        #expect(recovered == .completed(purchaseResult(plan: .silver)))
        #expect(await storeKit.purchases.count == 1)
        #expect(await storeKit.finishedTransactionIDs == ["purchase-tx"])
        #expect(await fetcher.calls().contains(.claim("festival", "purchase-jws", "Silver")))
        #expect(try loadDrafts(from: defaults).isEmpty)
    }

    @Test("Silverの既存資格は新しい購入を開始する前に拒否する")
    func blocksSilverPurchaseWhenEntitlementAlreadyExists() async {
        let storeKit = StoreKitClientSpy()
        let fetcher = SponsorshipDataFetcherSpy(
            availability: SponsorshipAvailabilityResponse(editionId: "edition", platinumCount: 0),
            entitlement: SponsorshipEntitlementResponse(editionId: "edition", plan: .silver)
        )
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher)

        await #expect(throws: AppError.be(.conflict("この祭典では既に協賛資格があります。"))) {
            try await usecase.purchase(
                festivalId: "festival", productId: .silverSingle, name: "Silver", userRole: .guest
            )
        }
        #expect(await storeKit.purchases.isEmpty)
    }

    @Test("claim通信失敗時はdraftを残し、次の購入操作で回復して削除する")
    func preservesAndRecoversDraftAfterClaimFailure() async throws {
        let defaults = SponsorshipDefaultsSpy()
        let storeKit = StoreKitClientSpy(purchaseOutcomeProvider: { productId, token in
            .purchased(transaction(productId: productId, token: token))
        })
        let offline = AppError.be(.network("offline"))
        let failedFetcher = readyFetcher(resultPlan: .silver, claimFailure: offline)
        let firstUsecase = makeUsecase(storeKit: storeKit, fetcher: failedFetcher, defaults: defaults)

        await #expect(throws: offline) {
            try await firstUsecase.purchase(
                festivalId: "festival", productId: .silverSingle, name: "Silver", userRole: .guest
            )
        }
        let pendingDrafts = try loadDrafts(from: defaults)
        #expect(pendingDrafts.count == 1)
        #expect(pendingDrafts[0].transactionId == "purchase-tx")
        #expect(await storeKit.finishedTransactionIDs.isEmpty)

        let recoveredFetcher = readyFetcher(resultPlan: .silver)
        let resumedUsecase = makeUsecase(storeKit: storeKit, fetcher: recoveredFetcher, defaults: defaults)
        let result = try await resumedUsecase.purchase(
            festivalId: "another-festival", productId: .silverSingle, name: "Changed", userRole: .guest
        )
        #expect(result == .completed(purchaseResult(plan: .silver)))
        #expect(await storeKit.finishedTransactionIDs == ["purchase-tx"])
        #expect(try loadDrafts(from: defaults).isEmpty)
    }

    @Test("過去取引が未完了一覧に残っていても別祭典のpending draftを維持する")
    func purchaseDoesNotDeleteNewDraftForClaimedHistoricalTransaction() async throws {
        let token = ownerID
        let historical = transaction(productId: SponsorshipProductID.goldSingle.rawValue, token: token)
        let pendingDraft = SponsorshipPurchaseDraft(
            festivalId: "new-festival", productId: .goldSingle, name: "New sponsor",
            ownerId: token.uuidString, appAccountToken: token, transactionId: nil
        )
        let defaults = SponsorshipDefaultsSpy()
        try saveDrafts([pendingDraft], to: defaults)
        let storeKit = StoreKitClientSpy(transactions: [historical])
        let claimedLookup = PurchaseLookupResponse(
            festivalId: "old-festival", editionId: "old-edition", name: "Old sponsor", isClaimed: true
        )
        let fetcher = SponsorshipDataFetcherSpy(lookupResult: claimedLookup)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)

        let outcome = try await usecase.purchase(
            festivalId: pendingDraft.festivalId, productId: .goldSingle,
            name: pendingDraft.name, userRole: .advertiser(token.uuidString)
        )

        #expect(outcome == .recoveryRequired(transactionId: nil))
        #expect(try loadDrafts(from: defaults) == [pendingDraft])
        #expect(await storeKit.purchases.isEmpty)
        #expect(await storeKit.finishedTransactionIDs == [historical.transactionId])
    }

    @Test("購入再試行は商品・Tokenだけで未紐付け取引をdraftへ結び付けない")
    func purchaseRetryRequiresExplicitTargetForUnlinkedTransaction() async throws {
        let token = ownerID
        let productID = SponsorshipProductID.goldSingle.rawValue
        let historical = StoreKitTransactionInfo(
            transactionId: "historical-tx", signedTransactionInfo: "historical-jws",
            appAccountToken: token, productId: productID
        )
        let pending = StoreKitTransactionInfo(
            transactionId: "pending-tx", signedTransactionInfo: "pending-jws",
            appAccountToken: token, productId: productID
        )
        let pendingDraft = SponsorshipPurchaseDraft(
            festivalId: "new-festival", productId: .goldSingle, name: "New sponsor",
            ownerId: token.uuidString, appAccountToken: token, transactionId: nil
        )
        let defaults = SponsorshipDefaultsSpy()
        try saveDrafts([pendingDraft], to: defaults)
        let storeKit = StoreKitClientSpy(transactions: [historical, pending])
        let claimedLookup = PurchaseLookupResponse(
            festivalId: "old-festival", editionId: "old-edition", name: "Old sponsor", isClaimed: true
        )
        let unclaimedLookup = PurchaseLookupResponse(
            festivalId: nil, editionId: nil, name: nil, isClaimed: false
        )
        let fetcher = SponsorshipDataFetcherSpy(
            claimResult: purchaseResult(plan: .gold),
            lookupResult: unclaimedLookup,
            lookupResultsBySignedTransactionInfo: [
                "historical-jws": claimedLookup,
                "pending-jws": unclaimedLookup
            ]
        )
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)

        #expect(
            try await usecase.purchase(
                festivalId: "new-festival", productId: .goldSingle,
                name: "New sponsor", userRole: .advertiser(token.uuidString)
            ) == .requiresInput(transactionId: "pending-tx", productId: .goldSingle))
        #expect(await fetcher.calls() == [.lookup("historical-jws"), .lookup("pending-jws")])
        #expect(await storeKit.purchases.isEmpty)
        #expect(await storeKit.finishedTransactionIDs == ["historical-tx"])
        #expect(try loadDrafts(from: defaults) == [pendingDraft])
    }

    @Test("復元は同じ商品・Tokenのpending draftを未紐付け取引へ自動関連付けしない")
    func restoreRequiresExplicitTargetForUnlinkedTransaction() async throws {
        let token = ownerID
        let productID = SponsorshipProductID.goldSingle.rawValue
        let historical = StoreKitTransactionInfo(
            transactionId: "historical-tx", signedTransactionInfo: "historical-jws",
            appAccountToken: token, productId: productID
        )
        let pending = StoreKitTransactionInfo(
            transactionId: "pending-tx", signedTransactionInfo: "pending-jws",
            appAccountToken: token, productId: productID
        )
        let pendingDraft = SponsorshipPurchaseDraft(
            festivalId: "new-festival", productId: .goldSingle, name: "New sponsor",
            ownerId: token.uuidString, appAccountToken: token, transactionId: nil
        )
        let defaults = SponsorshipDefaultsSpy()
        try saveDrafts([pendingDraft], to: defaults)
        let storeKit = StoreKitClientSpy(
            transactions: [pending],
            allTransactionHistory: [historical, pending]
        )
        let claimedLookup = PurchaseLookupResponse(
            festivalId: "old-festival", editionId: "old-edition", name: "Old sponsor", isClaimed: true
        )
        let unclaimedLookup = PurchaseLookupResponse(
            festivalId: nil, editionId: nil, name: nil, isClaimed: false
        )
        let fetcher = SponsorshipDataFetcherSpy(
            claimResult: purchaseResult(plan: .gold),
            lookupResult: unclaimedLookup,
            lookupResultsBySignedTransactionInfo: [
                "historical-jws": claimedLookup,
                "pending-jws": unclaimedLookup
            ]
        )
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)

        #expect(
            try await usecase.restorePurchases(userRole: .advertiser(token.uuidString))
                == .restored([
                    .alreadyClaimed(claimedLookup),
                    .requiresInput(transactionId: "pending-tx", productId: .goldSingle)
                ]))
        #expect(await fetcher.calls() == [.lookup("historical-jws"), .lookup("pending-jws")])
        #expect(await storeKit.finishedTransactionIDs == ["historical-tx"])
        #expect(try loadDrafts(from: defaults) == [pendingDraft])

        let recovered = try await usecase.recoverPurchase(
            transactionId: "pending-tx",
            festivalId: "explicit-festival",
            name: "Confirmed sponsor",
            userRole: .advertiser(token.uuidString)
        )
        #expect(recovered == .completed(purchaseResult(plan: .gold)))
        #expect(await fetcher.calls().contains(.claim("explicit-festival", "pending-jws", "Confirmed sponsor")))
        #expect(await storeKit.purchases.isEmpty)
        #expect(await storeKit.finishedTransactionIDs == ["historical-tx", "pending-tx"])
        #expect(try loadDrafts(from: defaults) == [pendingDraft])
    }

    @Test("過去履歴と取引ID確定済みの新規draftを復元で取り違えない")
    func restoreKeepsExplicitlyLinkedPendingDraftSeparateFromHistory() async throws {
        let token = ownerID
        let historical = StoreKitTransactionInfo(
            transactionId: "historical-tx", signedTransactionInfo: "historical-jws",
            appAccountToken: token, productId: SponsorshipProductID.goldSingle.rawValue
        )
        let pending = StoreKitTransactionInfo(
            transactionId: "pending-tx", signedTransactionInfo: "pending-jws",
            appAccountToken: token, productId: SponsorshipProductID.goldSingle.rawValue
        )
        let pendingDraft = SponsorshipPurchaseDraft(
            festivalId: "new-festival", productId: .goldSingle, name: "New sponsor",
            ownerId: token.uuidString, appAccountToken: token, transactionId: pending.transactionId
        )
        let defaults = SponsorshipDefaultsSpy()
        try saveDrafts([pendingDraft], to: defaults)
        let storeKit = StoreKitClientSpy(
            transactions: [pending],
            allTransactionHistory: [historical, pending]
        )
        let claimedLookup = PurchaseLookupResponse(
            festivalId: "old-festival", editionId: "old-edition", name: "Old sponsor", isClaimed: true
        )
        let unclaimedLookup = PurchaseLookupResponse(
            festivalId: nil, editionId: nil, name: nil, isClaimed: false
        )
        let fetcher = SponsorshipDataFetcherSpy(
            claimResult: purchaseResult(plan: .gold),
            lookupResult: unclaimedLookup,
            lookupResultsBySignedTransactionInfo: [
                "historical-jws": claimedLookup,
                "pending-jws": unclaimedLookup
            ]
        )
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)

        #expect(
            try await usecase.restorePurchases(userRole: .advertiser(token.uuidString))
                == .restored([
                    .alreadyClaimed(claimedLookup), .claimed(purchaseResult(plan: .gold))
                ]))
        #expect(
            await fetcher.calls() == [
                .lookup("historical-jws"),
                .lookup("pending-jws"),
                .claim("new-festival", "pending-jws", "New sponsor")
            ])
        #expect(await storeKit.finishedTransactionIDs == ["historical-tx", "pending-tx"])
        #expect(try loadDrafts(from: defaults).isEmpty)
    }

    @Test("指定した取引ID・祭典・掲載名だけを回復し、別祭典のdraftを保持する")
    func recoversExplicitTransactionWithoutReassigningOtherDraft() async throws {
        let token = ownerID
        let transaction = StoreKitTransactionInfo(
            transactionId: "unclaimed-tx", signedTransactionInfo: "unclaimed-jws",
            appAccountToken: token, productId: SponsorshipProductID.goldSingle.rawValue
        )
        let unrelatedDraft = SponsorshipPurchaseDraft(
            festivalId: "saved-festival", productId: .goldSingle, name: "Saved sponsor",
            ownerId: token.uuidString, appAccountToken: token, transactionId: nil
        )
        let defaults = SponsorshipDefaultsSpy()
        try saveDrafts([unrelatedDraft], to: defaults)
        let storeKit = StoreKitClientSpy(transactions: [transaction])
        let fetcher = readyFetcher(resultPlan: .gold)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)

        let outcome = try await usecase.recoverPurchase(
            transactionId: "unclaimed-tx",
            festivalId: "confirmed-festival",
            name: "Confirmed sponsor",
            userRole: .advertiser(token.uuidString)
        )

        #expect(outcome == .completed(purchaseResult(plan: .gold)))
        #expect(
            await fetcher.calls() == [
                .lookup("unclaimed-jws"),
                .claim("confirmed-festival", "unclaimed-jws", "Confirmed sponsor")
            ])
        #expect(await storeKit.purchases.isEmpty)
        #expect(await storeKit.finishedTransactionIDs == ["unclaimed-tx"])
        #expect(try loadDrafts(from: defaults) == [unrelatedDraft])
    }

    @Test("明示回復はStoreKit履歴にある取引だけを扱い、別広告主のTokenを拒否する")
    func explicitRecoveryRequiresStoreKitHistoryTransaction() async throws {
        let transaction = StoreKitTransactionInfo(
            transactionId: "finished-tx", signedTransactionInfo: "finished-jws",
            appAccountToken: ownerID, productId: SponsorshipProductID.goldSingle.rawValue
        )
        let finishedStoreKit = StoreKitClientSpy(allTransactionHistory: [transaction])
        let finishedFetcher = readyFetcher(resultPlan: .gold)
        let finishedUsecase = makeUsecase(storeKit: finishedStoreKit, fetcher: finishedFetcher)
        #expect(
            try await finishedUsecase.recoverPurchase(
                transactionId: "finished-tx", festivalId: "festival", name: "Gold",
                userRole: .advertiser(ownerID.uuidString)
            ) == .completed(purchaseResult(plan: .gold)))
        #expect(
            await finishedFetcher.calls() == [
                .lookup("finished-jws"), .claim("festival", "finished-jws", "Gold")
            ])
        #expect(await finishedStoreKit.finishedTransactionIDs == ["finished-tx"])

        let missingStoreKit = StoreKitClientSpy()
        let missingFetcher = readyFetcher(resultPlan: .gold)
        let missingUsecase = makeUsecase(storeKit: missingStoreKit, fetcher: missingFetcher)
        #expect(
            try await missingUsecase.recoverPurchase(
                transactionId: "missing-tx", festivalId: "festival", name: "Gold",
                userRole: .advertiser(ownerID.uuidString)
            ) == .recoveryRequired(transactionId: "missing-tx"))
        #expect(await missingFetcher.calls().isEmpty)

        let storeKit = StoreKitClientSpy(allTransactionHistory: [transaction])
        let fetcher = readyFetcher(resultPlan: .gold)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher)
        await #expect(throws: AppError.auth(.forbidden("この取引は現在の広告主のものではありません。"))) {
            try await usecase.recoverPurchase(
                transactionId: "finished-tx", festivalId: "festival", name: "Gold",
                userRole: .advertiser("00000000-0000-0000-0000-000000000052")
            )
        }
        #expect(await fetcher.calls().isEmpty)
        #expect(await storeKit.finishedTransactionIDs.isEmpty)
    }

    @Test("同一商品・Tokenの複数祭典draftは復元取引へ推測で関連付けない")
    func restoreDoesNotGuessBetweenFestivalDrafts() async throws {
        let token = ownerID
        let transaction = StoreKitTransactionInfo(
            transactionId: "unclaimed-tx", signedTransactionInfo: "unclaimed-jws",
            appAccountToken: token, productId: SponsorshipProductID.goldSingle.rawValue
        )
        let drafts = [
            SponsorshipPurchaseDraft(
                festivalId: "festival-a", productId: .goldSingle, name: "Sponsor A",
                ownerId: token.uuidString, appAccountToken: token, transactionId: nil
            ),
            SponsorshipPurchaseDraft(
                festivalId: "festival-b", productId: .goldSingle, name: "Sponsor B",
                ownerId: token.uuidString, appAccountToken: token, transactionId: nil
            )
        ]
        let defaults = SponsorshipDefaultsSpy()
        try saveDrafts(drafts, to: defaults)
        let storeKit = StoreKitClientSpy(
            transactions: [transaction], allTransactionHistory: [transaction]
        )
        let fetcher = SponsorshipDataFetcherSpy(
            lookupResult: PurchaseLookupResponse(
                festivalId: nil, editionId: nil, name: nil, isClaimed: false
            ))
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)

        #expect(
            try await usecase.restorePurchases(userRole: .advertiser(token.uuidString))
                == .restored([
                    .requiresInput(
                        transactionId: "unclaimed-tx", productId: .goldSingle
                    )
                ]))
        #expect(try loadDrafts(from: defaults) == drafts)
        #expect(await fetcher.calls() == [.lookup("unclaimed-jws")])
        #expect(await storeKit.finishedTransactionIDs.isEmpty)
    }

    @Test("過去取引の復元は別のtransactionIdが確定したdraftを保持する")
    func historicalRestorePreservesTransactionIdentifiedDraft() async throws {
        let token = ownerID
        let productID = SponsorshipProductID.goldSingle.rawValue
        let historical = StoreKitTransactionInfo(
            transactionId: "historical-tx", signedTransactionInfo: "historical-jws",
            appAccountToken: token, productId: productID
        )
        let newerDraft = SponsorshipPurchaseDraft(
            festivalId: "new-festival", productId: .goldSingle, name: "New sponsor",
            ownerId: token.uuidString, appAccountToken: token, transactionId: "pending-tx"
        )
        let defaults = SponsorshipDefaultsSpy()
        try saveDrafts([newerDraft], to: defaults)
        let storeKit = StoreKitClientSpy(allTransactionHistory: [historical])
        let claimedLookup = PurchaseLookupResponse(
            festivalId: "old-festival", editionId: "old-edition", name: "Old sponsor", isClaimed: true
        )
        let fetcher = SponsorshipDataFetcherSpy(lookupResult: claimedLookup)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)

        #expect(
            try await usecase.restorePurchases(userRole: .advertiser(token.uuidString))
                == .restored([
                    .alreadyClaimed(claimedLookup)
                ]))
        #expect(try loadDrafts(from: defaults) == [newerDraft])
        #expect(await storeKit.finishedTransactionIDs == ["historical-tx"])
        #expect(await fetcher.calls() == [.lookup("historical-jws")])
    }

    @Test("返金済み取引は明示復元時に資格を付与せず、draftも削除する")
    func finishesRevokedTransactionsWithoutClaiming() async throws {
        let token = ownerID
        let revoked = StoreKitTransactionInfo(
            transactionId: "refunded", signedTransactionInfo: "refunded-jws", appAccountToken: token,
            productId: "sponsorship.gold.single", revocationDate: .distantPast
        )
        let defaults = SponsorshipDefaultsSpy()
        let draft = SponsorshipPurchaseDraft(
            festivalId: "festival", productId: .goldSingle, name: "Gold",
            ownerId: token.uuidString, appAccountToken: token, transactionId: revoked.transactionId
        )
        try saveDrafts([draft], to: defaults)
        let storeKit = StoreKitClientSpy(transactions: [revoked])
        let fetcher = SponsorshipDataFetcherSpy()
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)

        #expect(
            try await usecase.restorePurchases(userRole: .advertiser(token.uuidString))
                == .restored([
                    .revoked(transactionId: "refunded")
                ]))
        #expect(await storeKit.synchronizationCalls == 1)
        #expect(await fetcher.calls().isEmpty)
        #expect(await storeKit.finishedTransactionIDs == ["refunded"])
        #expect(try loadDrafts(from: defaults).isEmpty)
    }

    @Test("既知取引の復元は資格を再付与せず、別の未紐付けdraftを保持する")
    func explicitRestorePreservesUnlinkedDraftForAnotherTransaction() async throws {
        let defaults = SponsorshipDefaultsSpy()
        let pendingStoreKit = StoreKitClientSpy(purchaseOutcome: .pending)
        let setupUsecase = makeUsecase(
            storeKit: pendingStoreKit, fetcher: readyFetcher(resultPlan: .silver), defaults: defaults
        )
        _ = try await setupUsecase.purchase(
            festivalId: "festival", productId: .silverSingle, name: "Silver", userRole: .guest
        )
        let draft = try #require(try loadDrafts(from: defaults).first)
        let transaction = StoreKitTransactionInfo(
            transactionId: "already-claimed", signedTransactionInfo: "known-jws",
            appAccountToken: draft.appAccountToken, productId: draft.productId.rawValue
        )
        let lookup = PurchaseLookupResponse(
            festivalId: "old-festival", editionId: "old-edition", name: "Original", isClaimed: true
        )
        let storeKit = StoreKitClientSpy(shouldSynchronize: true, transactions: [transaction])
        let fetcher = SponsorshipDataFetcherSpy(lookupResult: lookup)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher, defaults: defaults)

        #expect(try await usecase.restorePurchases(userRole: .guest) == .restored([.alreadyClaimed(lookup)]))
        #expect(await storeKit.synchronizationCalls == 1)
        #expect(await fetcher.calls() == [.lookup("known-jws")])
        #expect(await storeKit.finishedTransactionIDs == ["already-claimed"])
        #expect(try loadDrafts(from: defaults) == [draft])
    }

    @Test("明示的復元のキャンセルとlookup失敗は別結果にし、失敗取引をfinishしない")
    func distinguishesRestoreCancellationAndLookupFailure() async throws {
        let transaction = StoreKitTransactionInfo(
            transactionId: "restore-tx", signedTransactionInfo: "restore-jws", appAccountToken: ownerID,
            productId: "sponsorship.gold.single"
        )
        let cancelledStoreKit = StoreKitClientSpy(shouldSynchronize: false, allTransactionHistory: [transaction])
        let cancelledFetcher = SponsorshipDataFetcherSpy()
        let cancelledUsecase = makeUsecase(storeKit: cancelledStoreKit, fetcher: cancelledFetcher)
        #expect(try await cancelledUsecase.restorePurchases(userRole: .advertiser(ownerID.uuidString)) == .cancelled)
        #expect(await cancelledStoreKit.synchronizationCalls == 1)
        #expect(await cancelledFetcher.calls().isEmpty)

        let offline = AppError.be(.network("offline"))
        let storeKit = StoreKitClientSpy(allTransactionHistory: [transaction])
        let fetcher = SponsorshipDataFetcherSpy(lookupFailure: offline)
        let usecase = makeUsecase(storeKit: storeKit, fetcher: fetcher)
        #expect(
            try await usecase.restorePurchases(userRole: .advertiser(ownerID.uuidString))
                == .restored([
                    .failed(transactionId: "restore-tx", error: offline)
                ]))
        #expect(await storeKit.finishedTransactionIDs.isEmpty)
        #expect(await fetcher.calls() == [.lookup("restore-jws")])
    }
}

private let ownerID = UUID.fixture("00000000-0000-0000-0000-000000000051")

private func transaction(productId: String, token: UUID) -> StoreKitTransactionInfo {
    StoreKitTransactionInfo(
        transactionId: "purchase-tx", signedTransactionInfo: "purchase-jws", appAccountToken: token,
        originalTransactionId: "original-tx", productId: productId
    )
}

private func purchaseResult(plan: SponsorshipPlan) -> PurchaseResult {
    PurchaseResult(
        transactionId: "purchase-tx",
        sponsorship: Sponsorship(
            id: "sponsorship", editionId: "edition", ownerId: plan == .silver ? nil : ownerID.uuidString,
            name: plan == .silver ? "Silver sponsor" : "Gold", plan: plan, grantedAt: .distantPast
        ))
}

private func readyFetcher(
    resultPlan: SponsorshipPlan,
    claimFailure: AppError? = nil
) -> SponsorshipDataFetcherSpy {
    SponsorshipDataFetcherSpy(
        availability: SponsorshipAvailabilityResponse(editionId: "edition", platinumCount: 0),
        claimResult: purchaseResult(plan: resultPlan),
        lookupResult: PurchaseLookupResponse(festivalId: nil, editionId: nil, name: nil, isClaimed: false),
        entitlement: SponsorshipEntitlementResponse(editionId: "edition", plan: nil),
        claimFailure: claimFailure
    )
}

private func makeUsecase(
    storeKit: StoreKitClientSpy,
    fetcher: SponsorshipDataFetcherSpy,
    defaults: SponsorshipDefaultsSpy = SponsorshipDefaultsSpy()
) -> SponsorshipUsecase {
    withDependencies {
        $0[StoreKitClientKey.self] = storeKit
        $0[SponsorshipDataFetcherKey.self] = fetcher
        $0[UserDefaltsManagerKey.self] = defaults
        $0.values = .testFixture
    } operation: {
        SponsorshipUsecase()
    }
}

private func loadDrafts(from defaults: SponsorshipDefaultsSpy) throws -> [SponsorshipPurchaseDraft] {
    try defaults.loadSponsorshipPurchaseDrafts()
}

private func saveDrafts(_ drafts: [SponsorshipPurchaseDraft], to defaults: SponsorshipDefaultsSpy) throws {
    try defaults.saveSponsorshipPurchaseDrafts(drafts)
}

private actor FirstCallGate {
    private var hasPaused = false
    private var startContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func pauseFirstCall() async {
        guard !hasPaused else { return }
        hasPaused = true
        startContinuation?.resume()
        startContinuation = nil
        await withCheckedContinuation { releaseContinuation = $0 }
    }

    func waitUntilPaused() async {
        guard !hasPaused else { return }
        await withCheckedContinuation { startContinuation = $0 }
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

private actor TaskStartCounter {
    private var count = 0
    private var waiters: [(Int, CheckedContinuation<Void, Never>)] = []

    func signal() {
        count += 1
        let ready = waiters.filter { $0.0 <= count }
        waiters.removeAll { $0.0 <= count }
        ready.forEach { $0.1.resume() }
    }

    func waitFor(_ target: Int) async {
        guard count < target else { return }
        await withCheckedContinuation { waiters.append((target, $0)) }
    }
}
