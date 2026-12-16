import Dependencies
import Foundation
import Shared
import Testing
@testable import Backend

struct PurchaseUsecaseTest {
    @Test("返金済み JWS の再送は Apple の現在状態を確認して Credit を付与しない")
    func claimRejectsTransactionRevokedAfterOriginalJWSWasIssued() async {
        let store = makeStore()
        let original = makePurchase(store: store)
        let refunded = makePurchase(store: store, revocationDate: Date(timeIntervalSince1970: 2_000))
        let stores = StoreRepositorySpy(store: store)
        let credits = CreditRepositorySpy(account: CreditAccount(storeId: store.id, balance: 0))
        let purchases = PurchaseRepositorySpy()
        let appStore = AppStoreClientSpy(
            purchase: original, current: refunded,
            notification: .init(
                notificationUUID: nil,
                type: .other,
                signedDate: Date(timeIntervalSince1970: 2_000),
                purchase: nil
            ))

        await #expect(throws: Error.conflict("Apple で購入取引が返金済み、または内容が一致しません。")) {
            try await withDependencies {
                $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
                $0[StoreRepositoryKey.self] = stores
                $0[CreditRepositoryKey.self] = credits
                $0[PurchaseRepositoryKey.self] = purchases
                $0[AppStoreClientKey.self] = appStore
            } operation: {
                try await PurchaseUsecase().claim(
                    storeId: store.id,
                    signedTransactionInfo: "old-valid-jws",
                    user: .advertiser(store.ownerId)
                )
            }
        }

        #expect(await appStore.currentPurchaseCallCount == 1)
        #expect(await purchases.grantCalls.isEmpty)
    }

    @Test("返金されていない Credit 商品だけを現在状態照会後に付与する")
    func claimGrantsOnlyAfterCurrentAppleStatusIsVerified() async throws {
        let store = makeStore()
        let purchase = makePurchase(store: store)
        let stores = StoreRepositorySpy(store: store)
        let credits = CreditRepositorySpy(account: CreditAccount(storeId: store.id, balance: 10))
        let purchases = PurchaseRepositorySpy()
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: nil,
                type: .other,
                signedDate: Date(timeIntervalSince1970: 2_000),
                purchase: nil
            ))

        let result = try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[StoreRepositoryKey.self] = stores
            $0[CreditRepositoryKey.self] = credits
            $0[PurchaseRepositoryKey.self] = purchases
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().claim(
                storeId: store.id,
                signedTransactionInfo: "valid-jws",
                user: .advertiser(store.ownerId)
            )
        }

        #expect(result.creditedAmount == 500)
        #expect(result.balance == 510)
        #expect(await appStore.currentPurchaseCallCount == 1)
        #expect(await purchases.grantCalls.count == 1)
    }

    @Test("Credit 商品以外の REFUND 通知は台帳を書き換えない")
    func applyNotificationIgnoresNonCreditProducts() async throws {
        let store = makeStore()
        let otherProduct = makePurchase(store: store, productId: "unrelated-iap")
        let purchases = PurchaseRepositorySpy()
        let appStore = AppStoreClientSpy(
            purchase: otherProduct,
            notification: .init(
                notificationUUID: "notification-1",
                type: .refund,
                signedDate: Date(timeIntervalSince1970: 2_000),
                purchase: otherProduct
            ))

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = purchases
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().applyNotification(signedPayload: "valid-notification")
        }

        #expect(await purchases.refundMarkerCalls.isEmpty)
        #expect(await purchases.notificationCalls.isEmpty)
    }

    @Test("遅れて届いた古い REFUND は先に処理した REFUND_REVERSED を巻き戻さない")
    func ignoresOlderRefundAfterRefundReversed() async throws {
        let store = makeStore()
        let purchase = makePurchase(store: store)
        let firstRefundDate = Date(timeIntervalSince1970: 1_000)
        let reversalDate = Date(timeIntervalSince1970: 2_000)
        let record = PurchaseRecord(
            transactionId: purchase.transactionId,
            storeId: store.id,
            appAccountToken: store.purchaseAccountToken,
            productId: purchase.productId,
            creditedAmount: 500,
            purchasedAt: purchase.purchasedAt,
            environment: purchase.environment,
            creditGranted: true,
            refundStatus: .refunded,
            refundDeductedCredits: 500,
            lastRefundEventSignedDate: firstRefundDate,
            refundedAt: firstRefundDate
        )
        let purchases = PurchaseRepositorySpy(records: [record])
        let credits = CreditRepositorySpy(account: CreditAccount(storeId: store.id, balance: 0))
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: "reversal",
                type: .refundReversed,
                signedDate: reversalDate,
                purchase: purchase
            ))

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = purchases
            $0[CreditRepositoryKey.self] = credits
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            let usecase = PurchaseUsecase()
            try await usecase.applyNotification(signedPayload: "reversal")
            await appStore.setNotification(
                .init(
                    notificationUUID: "old-refund",
                    type: .refund,
                    signedDate: firstRefundDate,
                    purchase: purchase
                ))
            try await usecase.applyNotification(signedPayload: "old-refund")
        }

        let stored = try #require(await purchases.get(transactionId: purchase.transactionId))
        #expect(stored.refundStatus == .active)
        #expect(stored.refundDeductedCredits == 0)
        #expect(stored.lastRefundEventSignedDate == reversalDate)
        #expect(await purchases.notificationCalls.count == 1)
    }

    @Test("未付与の REFUND_REVERSED マーカーは古い REFUND を無視し、後続 Claim を一度だけ許可する")
    func reversalMarkerIgnoresOlderRefundAndAllowsOneClaim() async throws {
        let store = makeStore()
        let purchase = makePurchase(store: store)
        let oldRefundDate = Date(timeIntervalSince1970: 1_000)
        let reversalDate = Date(timeIntervalSince1970: 2_000)
        let purchases = PurchaseRepositorySpy()
        let credits = CreditRepositorySpy(account: CreditAccount(storeId: store.id, balance: 0))
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: "reversal",
                type: .refundReversed,
                signedDate: reversalDate,
                purchase: purchase
            ))

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[StoreRepositoryKey.self] = StoreRepositorySpy(store: store)
            $0[CreditRepositoryKey.self] = credits
            $0[PurchaseRepositoryKey.self] = purchases
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            let usecase = PurchaseUsecase()
            try await usecase.applyNotification(signedPayload: "reversal")
            await appStore.setNotification(
                .init(
                    notificationUUID: "old-refund",
                    type: .refund,
                    signedDate: oldRefundDate,
                    purchase: purchase
                ))
            try await usecase.applyNotification(signedPayload: "old-refund")
            _ = try await usecase.claim(
                storeId: store.id,
                signedTransactionInfo: "reissued-valid-jws",
                user: .advertiser(store.ownerId)
            )
        }

        let stored = try #require(await purchases.get(transactionId: purchase.transactionId))
        #expect(await purchases.refundMarkerCalls.count == 1)
        #expect(await purchases.grantCalls.count == 1)
        #expect(stored.creditGranted)
        #expect(stored.refundStatus == .active)
        #expect(stored.lastRefundEventSignedDate == reversalDate)
    }
    @Test("広告主が自分の店舗の残高を取得するとCreditAccountを返す")
    func creditsReturnsOwnedStoreBalance() async throws {
        let store = makeStore()
        let account = CreditAccount(storeId: store.id, balance: 42)
        let result = try await withDependencies {
            $0[StoreRepositoryKey.self] = StoreRepositorySpy(store: store)
            $0[CreditRepositoryKey.self] = CreditRepositorySpy(account: account)
        } operation: {
            try await PurchaseUsecase().credits(storeId: store.id, user: .advertiser(store.ownerId))
        }
        #expect(result.balance == 42)
        #expect(result.storeId == store.id)
    }

    @Test("存在しないCredit残高はゼロと捏造せずnotFoundを返す")
    func creditsRequiresExistingAccount() async {
        let store = makeStore()
        await #expect(throws: Error.notFound("Credit 残高が見つかりません。")) {
            try await withDependencies {
                $0[StoreRepositoryKey.self] = StoreRepositorySpy(store: store)
                $0[CreditRepositoryKey.self] = CreditRepositorySpy()
            } operation: {
                try await PurchaseUsecase().credits(storeId: store.id, user: .advertiser(store.ownerId))
            }
        }
    }

    @Test("所有者以外には購入履歴を開示せず、本人なら履歴取得を許可する")
    func historyChecksOwnerBeforeFetching() async throws {
        let store = makeStore()
        let repository = StoreRepositorySpy(store: store)
        let purchases = PurchaseRepositorySpy()

        await #expect(throws: Error.notFound("指定された店舗が見つかりません。")) {
            try await withDependencies {
                $0[StoreRepositoryKey.self] = repository
                $0[PurchaseRepositoryKey.self] = purchases
            } operation: {
                try await PurchaseUsecase().history(storeId: store.id, user: .advertiser("other-owner"))
            }
        }

        let history = try await withDependencies {
            $0[StoreRepositoryKey.self] = repository
            $0[PurchaseRepositoryKey.self] = purchases
        } operation: {
            try await PurchaseUsecase().history(storeId: store.id, user: .advertiser(store.ownerId))
        }
        #expect(history.isEmpty)
    }

    @Test("存在しない店舗への購入確定はApple検証を呼び出す前に拒否する")
    func claimRequiresOwnedStore() async {
        await #expect(throws: Error.notFound("指定された店舗が見つかりません。")) {
            try await withDependencies {
                $0[StoreRepositoryKey.self] = StoreRepositorySpy()
            } operation: {
                try await PurchaseUsecase().claim(
                    storeId: "missing",
                    signedTransactionInfo: "not-verified",
                    user: .advertiser("owner-1")
                )
            }
        }
    }

    @Test("Apple購入のAppAccountTokenが店舗と不一致ならCreditを付与しない")
    func claimRejectsAnotherStoreToken() async {
        let store = makeStore()
        let valid = makePurchase(store: store)
        let foreign = VerifiedPurchase(
            transactionId: valid.transactionId,
            appAccountToken: UUID(),
            productId: valid.productId,
            purchasedAt: valid.purchasedAt,
            environment: valid.environment,
            revocationDate: nil,
            isConsumable: true
        )
        let purchases = PurchaseRepositorySpy()
        let appStore = AppStoreClientSpy(
            purchase: foreign,
            notification: .init(
                notificationUUID: nil, type: .other,
                signedDate: Date(timeIntervalSince1970: 2_000), purchase: nil
            ))
        await #expect(throws: Error.forbidden("購入取引と店舗の購入 token が一致しません。")) {
            try await withDependencies {
                $0[StoreRepositoryKey.self] = StoreRepositorySpy(store: store)
                $0[AppStoreClientKey.self] = appStore
                $0[PurchaseRepositoryKey.self] = purchases
            } operation: {
                try await PurchaseUsecase().claim(
                    storeId: store.id,
                    signedTransactionInfo: "foreign-jws",
                    user: .advertiser(store.ownerId)
                )
            }
        }
        #expect(await purchases.grantCalls.isEmpty)
    }

    @Test("設定外の商品IDは購入検証後でもCreditの付与対象にしない")
    func claimRejectsUnconfiguredProduct() async {
        let store = makeStore()
        let purchase = makePurchase(store: store, productId: "unrelated-product")
        let purchases = PurchaseRepositorySpy()
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: nil, type: .other,
                signedDate: Date(timeIntervalSince1970: 2_000), purchase: nil
            ))
        await #expect(throws: Error.badRequest("対象外の商品または環境の取引です。")) {
            try await withDependencies {
                $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
                $0[StoreRepositoryKey.self] = StoreRepositorySpy(store: store)
                $0[PurchaseRepositoryKey.self] = purchases
                $0[AppStoreClientKey.self] = appStore
            } operation: {
                try await PurchaseUsecase().claim(
                    storeId: store.id,
                    signedTransactionInfo: "unrelated-jws",
                    user: .advertiser(store.ownerId)
                )
            }
        }
        #expect(await purchases.grantCalls.isEmpty)
        #expect(await appStore.currentPurchaseCallCount == 0)
    }

    @Test("未ログイン・管理者権限では購入Creditにアクセスできない")
    func rejectsNonAdvertiserCreditRequests() async {
        let store = makeStore()
        await #expect(throws: Error.unauthorized("広告主としてログインしてください。")) {
            try await PurchaseUsecase().credits(storeId: store.id, user: .guest)
        }
        await #expect(throws: Error.forbidden("広告主としてログインしてください。")) {
            try await withDependencies {
                $0[DistrictRepositoryKey.self] = DistrictRepositorySpy(districts: [
                    .mock(id: "district-1", festivalId: "festival-1")
                ])
            } operation: {
                try await PurchaseUsecase().credits(storeId: store.id, user: .district("district-1"))
            }
        }
        var inactive = District.mock(id: "district-1", festivalId: "festival-1")
        inactive.isActive = false
        await #expect(throws: Error.unauthorized("広告主としてログインしてください。")) {
            try await withDependencies {
                $0[DistrictRepositoryKey.self] = DistrictRepositorySpy(districts: [inactive])
            } operation: {
                try await PurchaseUsecase().credits(storeId: store.id, user: .district("district-1"))
            }
        }
    }

    @Test("Silver は会員・店舗なしで購入でき、ActiveEdition の資格と購入台帳を確定する")
    func claimsSilverWithoutAdvertiserOrStore() async throws {
        let edition = Edition(id: "edition-2026", festivalId: "festival-1", year: 2026)
        let purchase = makeSponsorshipPurchase()
        let repository = PurchaseRepositorySpy()
        let storeRepository = StoreRepositorySpy()
        let sponsorshipRepository = SponsorshipRepositorySpy()
        let activeEditions = ActiveEditionRepositorySpy(getHandler: { festivalId in
            ActiveEdition(festivalId: festivalId, editionId: edition.id)
        })
        let editionRepository = EditionRepositorySpy(getHandler: { id in id == edition.id ? edition : nil })
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: nil, type: .other, signedDate: purchase.purchasedAt, purchase: nil
            ))

        let result = try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = repository
            $0[SponsorshipRepositoryKey.self] = sponsorshipRepository
            $0[ActiveEditionRepositoryKey.self] = activeEditions
            $0[EditionRepositoryKey.self] = editionRepository
            $0[StoreRepositoryKey.self] = storeRepository
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().claimSponsorship(
                festivalId: edition.festivalId,
                signedTransactionInfo: "signed-silver-purchase",
                name: "  Silver supporter  ",
                user: .guest
            )
        }

        #expect(result.sponsorship?.editionId == edition.id)
        #expect(result.sponsorship?.name == "Silver supporter")
        #expect(result.sponsorship?.id != purchase.transactionId)
        #expect(await storeRepository.getOwnedCallCount == 0)
        #expect(await repository.sponsorshipPurchaseCalls.count == 1)
        #expect(await repository.sponsorshipPurchaseCalls.first?.festivalId == edition.festivalId)
        #expect(await repository.sponsorshipPurchaseCalls.first?.ownerId == nil)
        #expect(await repository.sponsorshipPurchaseCalls.first?.storeId == nil)
    }

    @Test("確定済み取引の再送は元の年度資格を返し再保存しない")
    func confirmedTransactionClaimIsIdempotent() async throws {
        let purchase = makeSponsorshipPurchase()
        let record = PurchaseRecord(
            transactionId: purchase.transactionId,
            originalTransactionId: purchase.originalTransactionId,
            festivalId: "festival-original", editionId: "edition-original",
            productId: purchase.productId, plan: .silver,
            purchasedAt: purchase.purchasedAt, environment: purchase.environment
        )
        let sponsorship = Sponsorship(
            id: "opaque-original", editionId: "edition-original", name: "Original name",
            plan: .silver, grantedAt: purchase.purchasedAt,
            sourceTransactionIds: [purchase.transactionId]
        )
        let repository = PurchaseRepositorySpy(records: [record])
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: nil, type: .other, signedDate: purchase.purchasedAt, purchase: nil
            ))

        let result = try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = repository
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: [sponsorship])
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().claimSponsorship(
                festivalId: "festival-original", signedTransactionInfo: "already-claimed-jws",
                name: "Changed name", user: .guest
            )
        }

        #expect(result.sponsorship?.id == sponsorship.id)
        #expect(result.sponsorship?.name == sponsorship.name)
        #expect(await repository.sponsorshipPurchaseCalls.isEmpty)
    }

    @Test("Gold は店舗を要求せず、Cognito sub 由来 Token が一致する広告主に付与する")
    func claimsGoldToAuthenticatedAdvertiserWithoutStore() async throws {
        let ownerId = "A7C271C4-5A82-4D18-85A8-31AA5B29A5EF"
        let ownerToken = UUID.fixture(ownerId)
        let edition = Edition(id: "edition-2026", festivalId: "festival-1", year: 2026)
        let purchase = makeSponsorshipPurchase(
            transactionId: "gold-transaction",
            originalTransactionId: "gold-series",
            appAccountToken: ownerToken,
            productId: "sponsorship.gold.single"
        )
        let repository = PurchaseRepositorySpy()
        let storeRepository = StoreRepositorySpy()
        let activeEditions = ActiveEditionRepositorySpy(getHandler: { festivalId in
            ActiveEdition(festivalId: festivalId, editionId: edition.id)
        })
        let editionRepository = EditionRepositorySpy(getHandler: { id in id == edition.id ? edition : nil })
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: nil, type: .other, signedDate: purchase.purchasedAt, purchase: nil
            ))

        let result = try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = repository
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy()
            $0[ActiveEditionRepositoryKey.self] = activeEditions
            $0[EditionRepositoryKey.self] = editionRepository
            $0[StoreRepositoryKey.self] = storeRepository
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().claimSponsorship(
                festivalId: edition.festivalId,
                signedTransactionInfo: "signed-gold-purchase",
                name: "Gold advertiser",
                user: .advertiser(ownerId)
            )
        }

        #expect(result.sponsorship?.plan == .gold)
        #expect(await storeRepository.getOwnedCallCount == 0)
        #expect(await repository.sponsorshipPurchaseCalls.first?.ownerId == ownerId)
        #expect(await repository.sponsorshipPurchaseCalls.first?.appAccountToken == ownerToken)
    }

    @Test("募集目安20件に達した後も決済済みPlatinum取引を確定する")
    func claimsPlatinumAfterAvailabilityThreshold() async throws {
        let ownerId = "B7C271C4-5A82-4D18-85A8-31AA5B29A5EF"
        let ownerToken = UUID.fixture(ownerId)
        let edition = Edition(id: "edition-2026", festivalId: "festival-1", year: 2026)
        let purchase = makeSponsorshipPurchase(
            transactionId: "platinum-21", originalTransactionId: "platinum-series-21",
            appAccountToken: ownerToken, productId: "sponsorship.platinum.single"
        )
        let existingSponsors = (0..<20).map { index in
            Sponsorship(
                id: "platinum-\(index)", editionId: edition.id, ownerId: "owner-\(index)",
                name: "Platinum \(index)", plan: .platinum,
                grantedAt: purchase.purchasedAt
            )
        }
        let repository = PurchaseRepositorySpy()

        let result = try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = repository
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: existingSponsors)
            $0[ActiveEditionRepositoryKey.self] = ActiveEditionRepositorySpy(getHandler: { festivalId in
                ActiveEdition(festivalId: festivalId, editionId: edition.id)
            })
            $0[EditionRepositoryKey.self] = EditionRepositorySpy(getHandler: { id in id == edition.id ? edition : nil })
            $0[AppStoreClientKey.self] = AppStoreClientSpy(
                purchase: purchase,
                notification: .init(
                    notificationUUID: nil, type: .other, signedDate: purchase.purchasedAt, purchase: nil
                ))
        } operation: {
            try await PurchaseUsecase().claimSponsorship(
                festivalId: edition.festivalId, signedTransactionInfo: "platinum-21-jws",
                name: "Twenty-first", user: .advertiser(ownerId)
            )
        }

        #expect(result.sponsorship?.plan == .platinum)
        #expect(await repository.sponsorshipPurchaseCalls.count == 1)
    }

    @Test("Gold の appAccountToken が認証主体と異なる場合は取引を保存しない")
    func rejectsAdvertiserTokenMismatch() async {
        let ownerId = "A7C271C4-5A82-4D18-85A8-31AA5B29A5EF"
        let purchase = makeSponsorshipPurchase(
            transactionId: "gold-transaction",
            originalTransactionId: "gold-series",
            appAccountToken: UUID(),
            productId: "sponsorship.gold.single"
        )
        let repository = PurchaseRepositorySpy()
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: nil, type: .other, signedDate: purchase.purchasedAt, purchase: nil
            ))

        await #expect(throws: Error.forbidden("広告主の認証情報と App Store の appAccountToken が一致しません。")) {
            try await withDependencies {
                $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
                $0[PurchaseRepositoryKey.self] = repository
                $0[AppStoreClientKey.self] = appStore
            } operation: {
                try await PurchaseUsecase().claimSponsorship(
                    festivalId: "festival-1",
                    signedTransactionInfo: "signed-gold-purchase",
                    name: "Gold advertiser",
                    user: .advertiser(ownerId)
                )
            }
        }
        #expect(await repository.sponsorshipPurchaseCalls.isEmpty)
    }

    @Test("同じ取引を別の祭典に再紐付けできない")
    func rejectsClaimingTransactionForAnotherFestival() async {
        let purchase = makeSponsorshipPurchase()
        let record = PurchaseRecord(
            transactionId: purchase.transactionId,
            originalTransactionId: purchase.originalTransactionId,
            festivalId: "festival-original",
            editionId: "edition-original",
            productId: purchase.productId,
            plan: .silver,
            purchasedAt: purchase.purchasedAt,
            environment: purchase.environment
        )
        let repository = PurchaseRepositorySpy(records: [record])
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: nil, type: .other, signedDate: purchase.purchasedAt, purchase: nil
            ))

        await #expect(throws: Error.conflict("この取引は別の祭典または広告主に確定済みです。")) {
            try await withDependencies {
                $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
                $0[PurchaseRepositoryKey.self] = repository
                $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: [
                    Sponsorship(
                        id: "opaque-id", editionId: "edition-original", name: "Silver", plan: .silver,
                        grantedAt: purchase.purchasedAt, sourceTransactionIds: [purchase.transactionId]
                    )
                ])
                $0[AppStoreClientKey.self] = appStore
            } operation: {
                try await PurchaseUsecase().claimSponsorship(
                    festivalId: "festival-other",
                    signedTransactionInfo: "signed-silver-purchase",
                    name: "Changed name",
                    user: .guest
                )
            }
        }
        #expect(await repository.sponsorshipPurchaseCalls.isEmpty)
    }

    @Test("同じoriginalTransactionIdの更新取引も元の祭典から移せない")
    func rejectsReassigningLinkedSeriesToAnotherFestival() async {
        let original = makeSponsorshipPurchase(
            transactionId: "silver-annual-1", originalTransactionId: "silver-annual-series",
            productId: "sponsorship.silver.annual"
        )
        let renewal = makeSponsorshipPurchase(
            transactionId: "silver-annual-2", originalTransactionId: "silver-annual-series",
            productId: "sponsorship.silver.annual", purchasedAt: Date(timeIntervalSince1970: 2_000)
        )
        let originalRecord = PurchaseRecord(
            transactionId: original.transactionId, originalTransactionId: original.originalTransactionId,
            festivalId: "festival-original", editionId: "edition-original",
            productId: original.productId, plan: .silver,
            purchasedAt: original.purchasedAt, environment: original.environment
        )
        let repository = PurchaseRepositorySpy(records: [originalRecord])
        let appStore = AppStoreClientSpy(
            purchase: renewal,
            notification: .init(
                notificationUUID: nil, type: .other, signedDate: renewal.purchasedAt, purchase: nil
            ))

        await #expect(throws: Error.conflict("この取引系列は別の祭典または広告主に確定済みです。")) {
            try await withDependencies {
                $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
                $0[PurchaseRepositoryKey.self] = repository
                $0[AppStoreClientKey.self] = appStore
            } operation: {
                try await PurchaseUsecase().claimSponsorship(
                    festivalId: "festival-other", signedTransactionInfo: "renewal-jws",
                    name: "Different name", user: .guest
                )
            }
        }

        #expect(await repository.sponsorshipPurchaseCalls.isEmpty)
    }

    @Test("同じ年額系列の別取引が有効なら一方の返金で協賛資格を取り消さない")
    func refundKeepsSponsorshipWithAnotherActiveSeriesTransaction() async throws {
        let ownerId = "A7C271C4-5A82-4D18-85A8-31AA5B29A5EF"
        let ownerToken = UUID.fixture(ownerId)
        let purchase = makeSponsorshipPurchase(
            transactionId: "annual-transaction-1",
            originalTransactionId: "annual-series",
            appAccountToken: ownerToken,
            productId: "sponsorship.gold.annual"
        )
        let renewed = makeSponsorshipPurchase(
            transactionId: "annual-transaction-2",
            originalTransactionId: "annual-series",
            appAccountToken: ownerToken,
            productId: "sponsorship.gold.annual"
        )
        let editionId = "edition-2026"
        let originalRecord = PurchaseRecord(
            transactionId: purchase.transactionId, originalTransactionId: purchase.originalTransactionId,
            ownerId: ownerId, appAccountToken: ownerToken, festivalId: "festival-1", editionId: editionId,
            productId: purchase.productId, plan: .gold, purchasedAt: purchase.purchasedAt,
            expiresAt: purchase.expiresAt, environment: purchase.environment
        )
        let renewalRecord = PurchaseRecord(
            transactionId: renewed.transactionId, originalTransactionId: renewed.originalTransactionId,
            ownerId: ownerId, appAccountToken: ownerToken, festivalId: "festival-1", editionId: editionId,
            productId: renewed.productId, plan: .gold, purchasedAt: renewed.purchasedAt,
            expiresAt: renewed.expiresAt, environment: renewed.environment
        )
        let sponsorship = Sponsorship(
            id: "opaque-id", editionId: editionId, ownerId: ownerId, name: "Gold advertiser",
            plan: .gold, grantedAt: purchase.purchasedAt,
            sourceTransactionIds: [purchase.transactionId, renewed.transactionId]
        )
        let repository = PurchaseRepositorySpy(records: [originalRecord, renewalRecord])
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: "refund-1", type: .refund,
                signedDate: Date(timeIntervalSince1970: 3_000), purchase: purchase
            ))

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = repository
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: [sponsorship])
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().applyNotification(signedPayload: "refund-1")
        }

        #expect(await repository.sponsorshipNotificationCalls.first?.refundStatus == .refunded)
        #expect(await repository.sponsorshipNotificationSponsorshipUpdates.first?.revokedAt == nil)
    }

    @Test("有効な取引根拠が残らない返金では年度資格を取り消す")
    func refundRevokesSponsorshipWithoutAnotherActiveSource() async throws {
        let purchase = makeSponsorshipPurchase()
        let record = PurchaseRecord(
            transactionId: purchase.transactionId,
            originalTransactionId: purchase.originalTransactionId,
            festivalId: "festival-1", editionId: "edition-2026",
            productId: purchase.productId, plan: .silver,
            purchasedAt: purchase.purchasedAt, environment: purchase.environment
        )
        let sponsorship = Sponsorship(
            id: "opaque-silver", editionId: "edition-2026", name: "Silver sponsor",
            plan: .silver, grantedAt: purchase.purchasedAt,
            sourceTransactionIds: [purchase.transactionId]
        )
        let refundDate = Date(timeIntervalSince1970: 2_000)
        let repository = PurchaseRepositorySpy(records: [record])
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: "refund", type: .refund, signedDate: refundDate, purchase: purchase
            ))

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = repository
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: [sponsorship])
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().applyNotification(signedPayload: "refund")
        }

        let refundedRecord = try #require(await repository.get(transactionId: purchase.transactionId))
        #expect(refundedRecord.refundStatus == .refunded)
        #expect(await repository.sponsorshipNotificationSponsorshipUpdates.first?.revokedAt == refundDate)
        #expect(await repository.sponsorshipNotificationSponsorshipUpdates.first?.revision == 1)
    }

    @Test("返金通知は購入系列が根拠を持つ複数年度の資格を再評価する")
    func refundReevaluatesSponsorshipsAcrossEditions() async throws {
        let original = makeSponsorshipPurchase(
            transactionId: "annual-transaction-2026",
            originalTransactionId: "annual-series-multi-year",
            productId: "sponsorship.silver.annual"
        )
        let renewal = makeSponsorshipPurchase(
            transactionId: "annual-transaction-2027",
            originalTransactionId: "annual-series-multi-year",
            productId: "sponsorship.silver.annual",
            purchasedAt: Date(timeIntervalSince1970: 2_000)
        )
        let originalRecord = PurchaseRecord(
            transactionId: original.transactionId, originalTransactionId: original.originalTransactionId,
            festivalId: "festival-1", editionId: "edition-2026",
            productId: original.productId, plan: .silver,
            purchasedAt: original.purchasedAt, environment: original.environment
        )
        let renewalRecord = PurchaseRecord(
            transactionId: renewal.transactionId, originalTransactionId: renewal.originalTransactionId,
            festivalId: "festival-1", editionId: "edition-2027",
            productId: renewal.productId, plan: .silver,
            purchasedAt: renewal.purchasedAt, environment: renewal.environment
        )
        let earlierSponsorship = Sponsorship(
            id: "silver-2026", editionId: "edition-2026", name: "Silver",
            plan: .silver, grantedAt: original.purchasedAt,
            sourceTransactionIds: [original.transactionId]
        )
        let currentSponsorship = Sponsorship(
            id: "silver-2027", editionId: "edition-2027", name: "Silver",
            plan: .silver, grantedAt: renewal.purchasedAt,
            revokedAt: Date(timeIntervalSince1970: 1_500),
            sourceTransactionIds: [renewal.transactionId]
        )
        let refundDate = Date(timeIntervalSince1970: 3_000)
        let repository = PurchaseRepositorySpy(records: [originalRecord, renewalRecord])
        let appStore = AppStoreClientSpy(
            purchase: original,
            notification: .init(
                notificationUUID: "refund-2026", type: .refund,
                signedDate: refundDate, purchase: original
            ))

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = repository
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(
                sponsorships: [earlierSponsorship, currentSponsorship]
            )
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().applyNotification(signedPayload: "refund-2026")
        }

        let updates = await repository.sponsorshipNotificationSponsorshipUpdates
        #expect(updates.count == 2)
        #expect(updates.first(where: { $0.editionId == "edition-2026" })?.revokedAt == refundDate)
        #expect(updates.first(where: { $0.editionId == "edition-2027" })?.revokedAt == nil)
    }

    @Test("同じ取引を根拠とする年度引継ぎ資格を返金と返金取消の両方で再評価する")
    func refundAndReversalReevaluateCarryForwardSponsorships() async throws {
        let purchase = makeSponsorshipPurchase(
            transactionId: "annual-transaction-2026",
            originalTransactionId: "annual-series-carry-forward",
            productId: "sponsorship.silver.annual"
        )
        let record = PurchaseRecord(
            transactionId: purchase.transactionId,
            originalTransactionId: purchase.originalTransactionId,
            festivalId: "festival-1", editionId: "edition-2026",
            productId: purchase.productId, plan: .silver,
            purchasedAt: purchase.purchasedAt, environment: purchase.environment
        )
        let refundDate = Date(timeIntervalSince1970: 3_000)
        let carriedEditions = ["edition-2026", "edition-2027"]
        let activeSponsorships = carriedEditions.map { editionId in
            Sponsorship(
                id: "silver-\(editionId)", editionId: editionId, name: "Silver",
                plan: .silver, grantedAt: purchase.purchasedAt,
                sourceTransactionIds: [purchase.transactionId]
            )
        }
        let purchases = PurchaseRepositorySpy(records: [record])
        let sponsorshipRepository = SponsorshipRepositorySpy(sponsorships: activeSponsorships)
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: "refund-carry-forward", type: .refund,
                signedDate: refundDate, purchase: purchase
            ))

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = purchases
            $0[SponsorshipRepositoryKey.self] = sponsorshipRepository
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            let usecase = PurchaseUsecase()
            try await usecase.applyNotification(signedPayload: "refund-carry-forward")
        }

        let refundUpdates = await purchases.sponsorshipNotificationSponsorshipUpdates
        #expect(refundUpdates.count == 2)
        for editionId in carriedEditions {
            #expect(refundUpdates.first(where: { $0.editionId == editionId })?.revokedAt == refundDate)
        }

        let refundedRecord = PurchaseRecord(
            transactionId: record.transactionId,
            originalTransactionId: record.originalTransactionId,
            festivalId: record.festivalId,
            editionId: record.editionId,
            productId: record.productId,
            plan: .silver,
            purchasedAt: record.purchasedAt,
            environment: record.environment,
            refundStatus: .refunded,
            lastRefundEventSignedDate: refundDate,
            refundedAt: refundDate
        )
        let revokedSponsorships = activeSponsorships.map { sponsorship in
            Sponsorship(
                id: sponsorship.id,
                editionId: sponsorship.editionId,
                name: sponsorship.name,
                plan: sponsorship.plan,
                grantedAt: sponsorship.grantedAt,
                revokedAt: refundDate,
                sourceTransactionIds: sponsorship.sourceTransactionIds,
                revision: 1
            )
        }
        let reversedPurchases = PurchaseRepositorySpy(records: [refundedRecord])
        let reversedAppStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: "refund-reversed-carry-forward", type: .refundReversed,
                signedDate: refundDate.addingTimeInterval(1_000), purchase: purchase
            ))

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = reversedPurchases
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: revokedSponsorships)
            $0[AppStoreClientKey.self] = reversedAppStore
        } operation: {
            try await PurchaseUsecase().applyNotification(signedPayload: "refund-reversed-carry-forward")
        }

        let reversalUpdates = await reversedPurchases.sponsorshipNotificationSponsorshipUpdates
        #expect(reversalUpdates.count == 2)
        for editionId in carriedEditions {
            #expect(reversalUpdates.first(where: { $0.editionId == editionId })?.revokedAt == nil)
        }
    }

    @Test("既知の系列に属する未Claim更新取引は元の祭典・掲載名と未確定年度を返す")
    func lookupReturnsKnownSeriesForUnclaimedRenewal() async throws {
        let original = makeSponsorshipPurchase(
            transactionId: "annual-transaction-1",
            originalTransactionId: "annual-series",
            productId: "sponsorship.silver.annual"
        )
        let renewal = makeSponsorshipPurchase(
            transactionId: "annual-transaction-2",
            originalTransactionId: "annual-series",
            productId: "sponsorship.silver.annual",
            purchasedAt: Date(timeIntervalSince1970: 2_000),
            expiresAt: Date(timeIntervalSince1970: 3_000)
        )
        let record = PurchaseRecord(
            transactionId: original.transactionId,
            originalTransactionId: original.originalTransactionId,
            festivalId: "festival-1", editionId: "edition-2026",
            productId: original.productId, plan: .silver,
            purchasedAt: original.purchasedAt, environment: original.environment
        )
        let sponsorship = Sponsorship(
            id: "opaque-silver", editionId: "edition-2026", name: "Silver sponsor",
            plan: .silver, grantedAt: original.purchasedAt,
            sourceTransactionIds: [original.transactionId]
        )
        let appStore = AppStoreClientSpy(
            purchase: renewal,
            notification: .init(
                notificationUUID: nil, type: .other, signedDate: renewal.purchasedAt, purchase: nil
            ))

        let result = try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = PurchaseRepositorySpy(records: [record])
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: [sponsorship])
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().lookup(signedTransactionInfo: "renewal-jws", user: .guest)
        }

        #expect(result.festivalId == "festival-1")
        #expect(result.editionId == nil)
        #expect(result.name == "Silver sponsor")
        #expect(!result.isClaimed)
    }

    @Test("既知系列の年額更新は同じ祭典の現行年度へ元の掲載名で確定する")
    func claimsKnownAnnualRenewalIntoActiveEdition() async throws {
        let original = makeSponsorshipPurchase(
            transactionId: "annual-transaction-1",
            originalTransactionId: "annual-series",
            productId: "sponsorship.silver.annual"
        )
        let renewal = makeSponsorshipPurchase(
            transactionId: "annual-transaction-2",
            originalTransactionId: "annual-series",
            productId: "sponsorship.silver.annual",
            purchasedAt: Date(timeIntervalSince1970: 2_000),
            expiresAt: Date(timeIntervalSince1970: 3_000)
        )
        let priorRecord = PurchaseRecord(
            transactionId: original.transactionId,
            originalTransactionId: original.originalTransactionId,
            festivalId: "festival-1", editionId: "edition-2026",
            productId: original.productId, plan: .silver,
            purchasedAt: original.purchasedAt, environment: original.environment
        )
        let priorSponsorship = Sponsorship(
            id: "opaque-silver-2026", editionId: "edition-2026", name: "Original sponsor name",
            plan: .silver, grantedAt: original.purchasedAt,
            sourceTransactionIds: [original.transactionId]
        )
        let currentEdition = Edition(id: "edition-2027", festivalId: "festival-1", year: 2027)
        let repository = PurchaseRepositorySpy(records: [priorRecord])
        let sponsorshipRepository = SponsorshipRepositorySpy(sponsorships: [priorSponsorship])
        let appStore = AppStoreClientSpy(
            purchase: renewal,
            notification: .init(
                notificationUUID: nil, type: .other, signedDate: renewal.purchasedAt, purchase: nil
            ))

        let result = try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = repository
            $0[SponsorshipRepositoryKey.self] = sponsorshipRepository
            $0[ActiveEditionRepositoryKey.self] = ActiveEditionRepositorySpy(getHandler: { festivalId in
                ActiveEdition(festivalId: festivalId, editionId: currentEdition.id)
            })
            $0[EditionRepositoryKey.self] = EditionRepositorySpy(getHandler: { id in
                id == currentEdition.id ? currentEdition : nil
            })
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().claimSponsorship(
                festivalId: currentEdition.festivalId,
                signedTransactionInfo: "annual-renewal-jws",
                name: "Changed name",
                user: .guest
            )
        }

        #expect(result.sponsorship?.editionId == currentEdition.id)
        #expect(result.sponsorship?.name == "Original sponsor name")
        #expect(await repository.sponsorshipPurchaseCalls.first?.festivalId == currentEdition.festivalId)
        #expect(await repository.sponsorshipPurchaseCalls.first?.editionId == currentEdition.id)
    }

    @Test("未紐付けの初回購入照会は祭典・年度・掲載名を空で返す")
    func lookupReturnsEmptyForUnboundFirstPurchase() async throws {
        let purchase = makeSponsorshipPurchase()
        let notificationMarker = PurchaseRecord(
            transactionId: purchase.transactionId,
            originalTransactionId: purchase.originalTransactionId,
            productId: purchase.productId, plan: .silver,
            purchasedAt: purchase.purchasedAt, environment: purchase.environment
        )
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: nil, type: .other, signedDate: purchase.purchasedAt, purchase: nil
            ))

        let result = try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = PurchaseRepositorySpy(records: [notificationMarker])
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy()
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().lookup(signedTransactionInfo: "unclaimed-jws", user: .guest)
        }

        #expect(result.festivalId == nil)
        #expect(result.editionId == nil)
        #expect(result.name == nil)
        #expect(!result.isClaimed)
    }

    @Test("個別取引まで確定済みの復元照会は元の掲載情報とclaim済み状態を返す")
    func lookupReturnsClaimedTransaction() async throws {
        let purchase = makeSponsorshipPurchase()
        let record = PurchaseRecord(
            transactionId: purchase.transactionId,
            originalTransactionId: purchase.originalTransactionId,
            festivalId: "festival-1", editionId: "edition-2026",
            productId: purchase.productId, plan: .silver,
            purchasedAt: purchase.purchasedAt, environment: purchase.environment
        )
        let sponsorship = Sponsorship(
            id: "opaque-silver", editionId: "edition-2026", name: "Confirmed name",
            plan: .silver, grantedAt: purchase.purchasedAt,
            sourceTransactionIds: [purchase.transactionId]
        )
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: nil, type: .other, signedDate: purchase.purchasedAt, purchase: nil
            ))

        let result = try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = PurchaseRepositorySpy(records: [record])
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: [sponsorship])
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().lookup(signedTransactionInfo: "claimed-jws", user: .guest)
        }

        #expect(result.festivalId == "festival-1")
        #expect(result.editionId == "edition-2026")
        #expect(result.name == "Confirmed name")
        #expect(result.isClaimed)
    }

    @Test("部分的に年度だけが紐付いた系列を未紐付けとして復元しない")
    func lookupRejectsPartiallyBoundSeries() async {
        let purchase = makeSponsorshipPurchase()
        let partialRecord = PurchaseRecord(
            transactionId: purchase.transactionId,
            originalTransactionId: purchase.originalTransactionId,
            editionId: "edition-without-festival",
            productId: purchase.productId,
            plan: .silver,
            purchasedAt: purchase.purchasedAt,
            environment: purchase.environment
        )
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: nil, type: .other, signedDate: purchase.purchasedAt, purchase: nil
            ))

        await #expect(throws: Error.conflict("購入系列の確定済み協賛情報が不完全です。")) {
            try await withDependencies {
                $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
                $0[PurchaseRepositoryKey.self] = PurchaseRepositorySpy(records: [partialRecord])
                $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy()
                $0[AppStoreClientKey.self] = appStore
            } operation: {
                try await PurchaseUsecase().lookup(signedTransactionInfo: "partially-bound-jws", user: .guest)
            }
        }
    }

    @Test("購入署名の検証失敗を未紐付け取引として返さない")
    func lookupPropagatesSignatureVerificationFailure() async {
        let purchase = makeSponsorshipPurchase()
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: nil, type: .other, signedDate: purchase.purchasedAt, purchase: nil
            ))
        await appStore.setPurchaseVerificationFailure()

        await #expect(throws: Error.badRequest("Apple の購入署名を検証できませんでした。")) {
            try await withDependencies {
                $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
                $0[PurchaseRepositoryKey.self] = PurchaseRepositorySpy()
                $0[AppStoreClientKey.self] = appStore
            } operation: {
                try await PurchaseUsecase().lookup(signedTransactionInfo: "invalid-jws", user: .guest)
            }
        }
        #expect(await appStore.currentPurchaseCallCount == 0)
    }

    @Test("返金済み取引から協賛資格を付与しない")
    func rejectsRefundedTransactionClaim() async {
        let purchase = makeSponsorshipPurchase()
        let refundedRecord = PurchaseRecord(
            transactionId: purchase.transactionId,
            originalTransactionId: purchase.originalTransactionId,
            productId: purchase.productId, plan: .silver,
            purchasedAt: purchase.purchasedAt, environment: purchase.environment,
            refundStatus: .refunded, refundedAt: Date(timeIntervalSince1970: 1_000)
        )
        let repository = PurchaseRepositorySpy(records: [refundedRecord])

        await #expect(throws: Error.conflict("返金済み取引は協賛に紐付けられません。")) {
            try await withDependencies {
                $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
                $0[PurchaseRepositoryKey.self] = repository
                $0[AppStoreClientKey.self] = AppStoreClientSpy(
                    purchase: purchase,
                    notification: .init(
                        notificationUUID: nil, type: .other, signedDate: purchase.purchasedAt, purchase: nil
                    ))
            } operation: {
                try await PurchaseUsecase().claimSponsorship(
                    festivalId: "festival-1", signedTransactionInfo: "refunded-jws",
                    name: "Silver sponsor", user: .guest
                )
            }
        }
        #expect(await repository.sponsorshipPurchaseCalls.isEmpty)
    }

    @Test("保存済みの当年度Silver資格は年額期限切れ後も署名取引から確認できる")
    func silverEntitlementSurvivesAnnualExpiration() async throws {
        let expiredAt = Date(timeIntervalSince1970: 1_000)
        let purchase = makeSponsorshipPurchase(
            transactionId: "silver-annual-transaction",
            originalTransactionId: "silver-annual-series",
            productId: "sponsorship.silver.annual",
            purchasedAt: Date(timeIntervalSince1970: 500),
            expiresAt: expiredAt
        )
        let edition = Edition(id: "edition-2026", festivalId: "festival-1", year: 2026)
        let record = PurchaseRecord(
            transactionId: purchase.transactionId,
            originalTransactionId: purchase.originalTransactionId,
            festivalId: edition.festivalId, editionId: edition.id,
            productId: purchase.productId, plan: .silver,
            purchasedAt: purchase.purchasedAt, expiresAt: expiredAt,
            environment: purchase.environment
        )
        let sponsorship = Sponsorship(
            id: "opaque-silver", editionId: edition.id, name: "Silver sponsor",
            plan: .silver, grantedAt: purchase.purchasedAt,
            sourceTransactionIds: [purchase.transactionId]
        )
        let activeEditions = ActiveEditionRepositorySpy(getHandler: { festivalId in
            ActiveEdition(festivalId: festivalId, editionId: edition.id)
        })
        let editionRepository = EditionRepositorySpy(getHandler: { id in id == edition.id ? edition : nil })

        let result = try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = PurchaseRepositorySpy(records: [record])
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: [sponsorship])
            $0[ActiveEditionRepositoryKey.self] = activeEditions
            $0[EditionRepositoryKey.self] = editionRepository
            $0[AppStoreClientKey.self] = AppStoreClientSpy(
                purchase: purchase,
                notification: .init(
                    notificationUUID: nil, type: .other, signedDate: purchase.purchasedAt, purchase: nil
                ))
        } operation: {
            try await PurchaseUsecase().entitlement(
                festivalId: edition.festivalId,
                signedTransactionInfos: ["expired-but-unrevoked-jws"],
                user: .guest
            )
        }

        #expect(result.editionId == edition.id)
        #expect(result.plan == .silver)
    }

    @Test("通知未着の年額更新取引も既知系列の有効な年度資格を確認できる")
    func silverEntitlementUsesKnownSeriesForUnrecordedRenewal() async throws {
        let original = makeSponsorshipPurchase(
            transactionId: "silver-annual-original",
            originalTransactionId: "silver-annual-series",
            productId: "sponsorship.silver.annual",
            purchasedAt: Date(timeIntervalSince1970: 500),
            expiresAt: Date(timeIntervalSince1970: 1_000)
        )
        let renewal = makeSponsorshipPurchase(
            transactionId: "silver-annual-renewal",
            originalTransactionId: original.originalTransactionId,
            productId: "sponsorship.silver.annual",
            purchasedAt: Date(timeIntervalSince1970: 1_500),
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let edition = Edition(id: "edition-2026", festivalId: "festival-1", year: 2026)
        let originalRecord = PurchaseRecord(
            transactionId: original.transactionId,
            originalTransactionId: original.originalTransactionId,
            festivalId: edition.festivalId,
            editionId: edition.id,
            productId: original.productId,
            plan: .silver,
            purchasedAt: original.purchasedAt,
            expiresAt: original.expiresAt,
            environment: original.environment
        )
        let sponsorship = Sponsorship(
            id: "opaque-silver",
            editionId: edition.id,
            name: "Silver sponsor",
            plan: .silver,
            grantedAt: original.purchasedAt,
            sourceTransactionIds: [original.transactionId]
        )
        let appStore = AppStoreClientSpy(
            purchase: renewal,
            notification: .init(
                notificationUUID: nil,
                type: .other,
                signedDate: renewal.purchasedAt,
                purchase: nil
            ))

        let result = try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = PurchaseRepositorySpy(records: [originalRecord])
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: [sponsorship])
            $0[ActiveEditionRepositoryKey.self] = ActiveEditionRepositorySpy(getHandler: { festivalId in
                ActiveEdition(festivalId: festivalId, editionId: edition.id)
            })
            $0[EditionRepositoryKey.self] = EditionRepositorySpy(getHandler: { id in id == edition.id ? edition : nil })
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().entitlement(
                festivalId: edition.festivalId,
                signedTransactionInfos: ["renewal-with-notification-pending"],
                user: .guest
            )
        }

        #expect(result.editionId == edition.id)
        #expect(result.plan == .silver)
        #expect(await appStore.currentPurchaseCallCount == 1)
    }

    @Test("広告主の当年度Gold資格は店舗登録や購入JWSなしで本人確認できる")
    func advertiserEntitlementDoesNotRequireStoreOrPurchaseJWS() async throws {
        let ownerId = "advertiser-owner"
        let edition = Edition(id: "edition-2026", festivalId: "festival-1", year: 2026)
        let sponsorship = Sponsorship(
            id: "opaque-gold", editionId: edition.id, ownerId: ownerId,
            name: "Gold sponsor", plan: .gold, grantedAt: Date(timeIntervalSince1970: 500)
        )
        let activeEditions = ActiveEditionRepositorySpy(getHandler: { festivalId in
            ActiveEdition(festivalId: festivalId, editionId: edition.id)
        })

        let result = try await withDependencies {
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: [sponsorship])
            $0[ActiveEditionRepositoryKey.self] = activeEditions
            $0[EditionRepositoryKey.self] = EditionRepositorySpy(getHandler: { id in id == edition.id ? edition : nil })
        } operation: {
            try await PurchaseUsecase().entitlement(
                festivalId: edition.festivalId,
                signedTransactionInfos: [],
                user: .advertiser(ownerId)
            )
        }

        #expect(result.editionId == edition.id)
        #expect(result.plan == .gold)
    }

    @Test("返金取消後に遅れて届いた古い返金通知は年度資格を取り消さない")
    func olderRefundDoesNotUndoRefundReversal() async throws {
        let purchase = makeSponsorshipPurchase(transactionId: "refund-target", originalTransactionId: "refund-series")
        let originalRefundDate = Date(timeIntervalSince1970: 1_000)
        let reversalDate = Date(timeIntervalSince1970: 2_000)
        let record = PurchaseRecord(
            transactionId: purchase.transactionId,
            originalTransactionId: purchase.originalTransactionId,
            festivalId: "festival-1", editionId: "edition-2026",
            productId: purchase.productId, plan: .silver,
            purchasedAt: purchase.purchasedAt, environment: purchase.environment,
            refundStatus: .refunded, lastRefundEventSignedDate: originalRefundDate,
            refundedAt: originalRefundDate
        )
        let sponsorship = Sponsorship(
            id: "opaque-silver", editionId: "edition-2026", name: "Silver sponsor",
            plan: .silver, grantedAt: purchase.purchasedAt,
            revokedAt: originalRefundDate, sourceTransactionIds: [purchase.transactionId]
        )
        let repository = PurchaseRepositorySpy(records: [record])
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: "reversal", type: .refundReversed, signedDate: reversalDate, purchase: purchase
            ))

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = repository
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: [sponsorship])
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            let usecase = PurchaseUsecase()
            try await usecase.applyNotification(signedPayload: "refund-reversed")
            await appStore.setNotification(
                .init(
                    notificationUUID: "old-refund", type: .refund,
                    signedDate: originalRefundDate, purchase: purchase
                ))
            try await usecase.applyNotification(signedPayload: "old-refund")
        }

        let updatedRecord = try #require(await repository.get(transactionId: purchase.transactionId))
        #expect(updatedRecord.refundStatus == .active)
        #expect(updatedRecord.lastRefundEventSignedDate == reversalDate)
        #expect(await repository.sponsorshipNotificationCalls.count == 1)
        #expect(await repository.sponsorshipNotificationSponsorshipUpdates.first?.revokedAt == nil)
    }

    @Test("既知の年額系列のDID_RENEWは現行年度へ元の掲載名で資格を付与する")
    func didRenewGrantsCurrentEditionForKnownSeries() async throws {
        let original = makeSponsorshipPurchase(
            transactionId: "annual-original",
            originalTransactionId: "annual-original-series",
            productId: "sponsorship.silver.annual"
        )
        let renewal = makeSponsorshipPurchase(
            transactionId: "annual-renewal",
            originalTransactionId: "annual-original-series",
            productId: "sponsorship.silver.annual",
            purchasedAt: Date(timeIntervalSince1970: 2_000),
            expiresAt: Date(timeIntervalSince1970: 3_000)
        )
        let oldRecord = PurchaseRecord(
            transactionId: original.transactionId,
            originalTransactionId: original.originalTransactionId,
            festivalId: "festival-1", editionId: "edition-2026",
            productId: original.productId, plan: .silver,
            purchasedAt: original.purchasedAt, environment: original.environment
        )
        let oldSponsorship = Sponsorship(
            id: "opaque-silver-2026", editionId: "edition-2026", name: "Original name",
            plan: .silver, grantedAt: original.purchasedAt,
            sourceTransactionIds: [original.transactionId]
        )
        let newEdition = Edition(id: "edition-2027", festivalId: "festival-1", year: 2027)
        let repository = PurchaseRepositorySpy(records: [oldRecord])
        let appStore = AppStoreClientSpy(
            purchase: renewal,
            notification: .init(
                notificationUUID: "renewed", type: .didRenew,
                signedDate: renewal.purchasedAt, purchase: renewal
            ))

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = repository
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: [oldSponsorship])
            $0[ActiveEditionRepositoryKey.self] = ActiveEditionRepositorySpy(getHandler: { festivalId in
                ActiveEdition(festivalId: festivalId, editionId: newEdition.id)
            })
            $0[EditionRepositoryKey.self] = EditionRepositorySpy(getHandler: { id in
                id == newEdition.id ? newEdition : nil
            })
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().applyNotification(signedPayload: "renewed")
        }

        let renewedRecord = try #require(await repository.get(transactionId: renewal.transactionId))
        #expect(renewedRecord.festivalId == newEdition.festivalId)
        #expect(renewedRecord.editionId == newEdition.id)
        #expect(await repository.sponsorshipPurchaseCalls.first?.plan == .silver)
        #expect(await repository.sponsorshipPurchaseCalls.first?.editionId == newEdition.id)
        #expect(await repository.sponsorshipSnapshot().first?.name == "Original name")
    }

    @Test("返金取消後に遅れて届く古いDID_RENEWも未紐付け更新資格を確定する")
    func delayedDidRenewAfterRefundReversedStillBindsKnownAnnualSeries() async throws {
        let original = makeSponsorshipPurchase(
            transactionId: "annual-original-before-reversal",
            originalTransactionId: "annual-series-before-reversal",
            productId: "sponsorship.silver.annual"
        )
        let renewal = makeSponsorshipPurchase(
            transactionId: "annual-renewal-after-reversal",
            originalTransactionId: original.originalTransactionId,
            productId: "sponsorship.silver.annual",
            purchasedAt: Date(timeIntervalSince1970: 2_000),
            expiresAt: Date(timeIntervalSince1970: 3_000)
        )
        let originalRecord = PurchaseRecord(
            transactionId: original.transactionId,
            originalTransactionId: original.originalTransactionId,
            festivalId: "festival-1", editionId: "edition-2026",
            productId: original.productId, plan: .silver,
            purchasedAt: original.purchasedAt, environment: original.environment
        )
        let refundDate = Date(timeIntervalSince1970: 2_500)
        let renewalDate = Date(timeIntervalSince1970: 3_000)
        let reversalDate = Date(timeIntervalSince1970: 4_000)
        let originalSponsorship = Sponsorship(
            id: "opaque-silver-original", editionId: "edition-2026", name: "Original name",
            plan: .silver, grantedAt: original.purchasedAt,
            sourceTransactionIds: [original.transactionId]
        )
        let newEdition = Edition(id: "edition-2027", festivalId: "festival-1", year: 2027)
        let repository = PurchaseRepositorySpy(records: [originalRecord])
        let sponsorshipRepository = SponsorshipRepositorySpy(sponsorships: [originalSponsorship])
        let appStore = AppStoreClientSpy(
            purchase: renewal,
            notification: .init(
                notificationUUID: "renewal-refund", type: .refund,
                signedDate: refundDate, purchase: renewal
            ))

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = repository
            $0[SponsorshipRepositoryKey.self] = sponsorshipRepository
            $0[ActiveEditionRepositoryKey.self] = ActiveEditionRepositorySpy(getHandler: { festivalId in
                ActiveEdition(festivalId: festivalId, editionId: newEdition.id)
            })
            $0[EditionRepositoryKey.self] = EditionRepositorySpy(getHandler: { id in
                id == newEdition.id ? newEdition : nil
            })
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            let usecase = PurchaseUsecase()
            try await usecase.applyNotification(signedPayload: "renewal-refund")
            await appStore.setNotification(
                .init(
                    notificationUUID: "renewal-refund-reversed", type: .refundReversed,
                    signedDate: reversalDate, purchase: renewal
                ))
            try await usecase.applyNotification(signedPayload: "renewal-refund-reversed")

            let reversedMarker = try #require(await repository.get(transactionId: renewal.transactionId))
            #expect(reversedMarker.editionId == newEdition.id)
            #expect(reversedMarker.refundStatus == .active)
            #expect(reversedMarker.lastRefundEventSignedDate == reversalDate)
            let sponsorshipSnapshot = await repository.sponsorshipSnapshot()
            let pendingSponsorship = try #require(
                sponsorshipSnapshot.first(where: { $0.editionId == newEdition.id })
            )
            try await sponsorshipRepository.put(pendingSponsorship)

            await appStore.setNotification(
                .init(
                    notificationUUID: "delayed-did-renew", type: .didRenew,
                    signedDate: renewalDate, purchase: renewal
                ))
            try await usecase.applyNotification(signedPayload: "delayed-did-renew")
        }

        let confirmedRenewal = try #require(await repository.get(transactionId: renewal.transactionId))
        #expect(confirmedRenewal.editionId == newEdition.id)
        #expect(confirmedRenewal.refundStatus == .active)
        #expect(confirmedRenewal.lastRefundEventSignedDate == reversalDate)
        #expect(await repository.sponsorshipPurchaseCalls.first?.editionId == newEdition.id)
        #expect(await repository.sponsorshipPurchaseCalls.first?.lastRefundEventSignedDate == reversalDate)
    }

    @Test("REFUND後のDID_RENEWをREFUND_REVERSEDが解消したら年度資格に紐付ける")
    func refundReversedAfterDidRenewBindsAnnualSeries() async throws {
        let original = makeSponsorshipPurchase(
            transactionId: "annual-original-refund-first",
            originalTransactionId: "annual-series-refund-first",
            productId: "sponsorship.silver.annual"
        )
        let renewal = makeSponsorshipPurchase(
            transactionId: "annual-renewal-refund-first",
            originalTransactionId: original.originalTransactionId,
            productId: "sponsorship.silver.annual",
            purchasedAt: Date(timeIntervalSince1970: 2_000),
            expiresAt: Date(timeIntervalSince1970: 3_000)
        )
        let originalRecord = PurchaseRecord(
            transactionId: original.transactionId,
            originalTransactionId: original.originalTransactionId,
            festivalId: "festival-1", editionId: "edition-2026",
            productId: original.productId, plan: .silver,
            purchasedAt: original.purchasedAt, environment: original.environment
        )
        let refundDate = Date(timeIntervalSince1970: 2_500)
        let renewalDate = Date(timeIntervalSince1970: 3_000)
        let reversalDate = Date(timeIntervalSince1970: 4_000)
        let originalSponsorship = Sponsorship(
            id: "opaque-silver-refund-first", editionId: "edition-2026", name: "Original name",
            plan: .silver, grantedAt: original.purchasedAt,
            sourceTransactionIds: [original.transactionId]
        )
        let newEdition = Edition(id: "edition-2027", festivalId: "festival-1", year: 2027)
        let repository = PurchaseRepositorySpy(records: [originalRecord])
        let appStore = AppStoreClientSpy(
            purchase: renewal,
            notification: .init(
                notificationUUID: "refund-first", type: .refund,
                signedDate: refundDate, purchase: renewal
            ))

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = repository
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: [originalSponsorship])
            $0[ActiveEditionRepositoryKey.self] = ActiveEditionRepositorySpy(getHandler: { festivalId in
                ActiveEdition(festivalId: festivalId, editionId: newEdition.id)
            })
            $0[EditionRepositoryKey.self] = EditionRepositorySpy(getHandler: { id in
                id == newEdition.id ? newEdition : nil
            })
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            let usecase = PurchaseUsecase()
            try await usecase.applyNotification(signedPayload: "refund-first")
            await appStore.setNotification(
                .init(
                    notificationUUID: "did-renew-after-refund", type: .didRenew,
                    signedDate: renewalDate, purchase: renewal
                ))
            try await usecase.applyNotification(signedPayload: "did-renew-after-refund")

            let refundedRenewal = try #require(await repository.get(transactionId: renewal.transactionId))
            #expect(refundedRenewal.refundStatus == .refunded)
            #expect(refundedRenewal.editionId == nil)

            await appStore.setNotification(
                .init(
                    notificationUUID: "refund-reversed-after-renewal", type: .refundReversed,
                    signedDate: reversalDate, purchase: renewal
                ))
            try await usecase.applyNotification(signedPayload: "refund-reversed-after-renewal")
        }

        let restoredRenewal = try #require(await repository.get(transactionId: renewal.transactionId))
        #expect(restoredRenewal.refundStatus == .active)
        #expect(restoredRenewal.editionId == newEdition.id)
        #expect(restoredRenewal.lastRefundEventSignedDate == reversalDate)
        #expect(await repository.sponsorshipPurchaseCalls.last?.editionId == newEdition.id)
    }

    @Test("別の返金元が読み取り後に変わったら再読込して資格を再評価する")
    func refundRetriesWhenAnotherPurchaseSourceChangedAfterRead() async throws {
        let activeA = sponsorshipRecordForConcurrency(
            transactionId: "source-a", originalTransactionId: "concurrent-series", status: .active
        )
        let refundedA = sponsorshipRecordForConcurrency(
            transactionId: "source-a", originalTransactionId: "concurrent-series", status: .refunded,
            lastRefundDate: Date(timeIntervalSince1970: 3_000)
        )
        let sourceB = sponsorshipRecordForConcurrency(
            transactionId: "source-b", originalTransactionId: "concurrent-series", status: .active
        )
        let refundDate = Date(timeIntervalSince1970: 4_000)
        let purchaseB = makeSponsorshipPurchase(
            transactionId: sourceB.transactionId,
            originalTransactionId: sourceB.originalTransactionId,
            productId: "sponsorship.silver.single",
            purchasedAt: sourceB.purchasedAt
        )
        let sponsorship = Sponsorship(
            id: "opaque-concurrent", editionId: "edition-2026", name: "Silver",
            plan: .silver, grantedAt: activeA.purchasedAt,
            sourceTransactionIds: [activeA.transactionId, sourceB.transactionId], revision: 7
        )
        let repository = PurchaseRepositorySpy(
            records: [refundedA, sourceB],
            seriesSnapshots: [[activeA, sourceB]]
        )
        let appStore = AppStoreClientSpy(
            purchase: purchaseB,
            notification: .init(
                notificationUUID: "concurrent-refund", type: .refund,
                signedDate: refundDate, purchase: purchaseB
            ))

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = repository
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: [sponsorship])
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().applyNotification(signedPayload: "concurrent-refund")
        }

        #expect(await repository.sponsorshipNotificationCalls.count == 2)
        let sourceBAfter = try await repository.get(transactionId: sourceB.transactionId)
        #expect(sourceBAfter?.refundStatus == .refunded)
        #expect(await repository.sponsorshipNotificationSponsorshipUpdates.last?.revokedAt == refundDate)
    }

    @Test("初回の購読通知は祭典・広告主を推測せず未紐付けとして保存する")
    func firstSubscriptionNotificationRemainsUnbound() async throws {
        let purchase = makeSponsorshipPurchase(
            transactionId: "new-annual-transaction",
            originalTransactionId: "new-annual-series",
            productId: "sponsorship.silver.annual"
        )
        let repository = PurchaseRepositorySpy()
        let appStore = AppStoreClientSpy(
            purchase: purchase,
            notification: .init(
                notificationUUID: "subscribed", type: .subscribed,
                signedDate: Date(timeIntervalSince1970: 2_000), purchase: purchase
            ))

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = makeEnvironment()
            $0[PurchaseRepositoryKey.self] = repository
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy()
            $0[AppStoreClientKey.self] = appStore
        } operation: {
            try await PurchaseUsecase().applyNotification(signedPayload: "subscribed")
        }

        let marker = try #require(await repository.get(transactionId: purchase.transactionId))
        #expect(marker.originalTransactionId == purchase.originalTransactionId)
        #expect(marker.festivalId == nil)
        #expect(marker.editionId == nil)
        #expect(marker.ownerId == nil)
    }

}

private func sponsorshipRecordForConcurrency(
    transactionId: String,
    originalTransactionId: String,
    status: PurchaseRefundStatus,
    lastRefundDate: Date? = nil
) -> PurchaseRecord {
    PurchaseRecord(
        transactionId: transactionId,
        originalTransactionId: originalTransactionId,
        festivalId: "festival-1", editionId: "edition-2026",
        productId: "sponsorship.silver.single", plan: .silver,
        purchasedAt: Date(timeIntervalSince1970: 1_000), environment: "Sandbox",
        refundStatus: status, lastRefundEventSignedDate: lastRefundDate
    )
}

private func makeEnvironment() -> AdvertisingEnvironment {
    AdvertisingEnvironment(environment: [
        "APP_STORE_ENVIRONMENT": "sandbox",
        "STORE_CREDIT_PRODUCT_ID_500": "credit-500"
    ])
}

private func makeStore() -> Store {
    Store(
        id: "store-1",
        festivalId: "festival-1",
        ownerId: "advertiser-1",
        purchaseAccountToken: UUID.fixture("00000000-0000-0000-0000-000000000001"),
        name: "Store",
        address: "Address",
        coordinate: Coordinate(latitude: 35, longitude: 139),
        businessHours: ""
    )
}

private func makePurchase(store: Store, productId: String = "credit-500", revocationDate: Date? = nil)
    -> VerifiedPurchase
{
    VerifiedPurchase(
        transactionId: "transaction-1",
        appAccountToken: store.purchaseAccountToken,
        productId: productId,
        purchasedAt: Date(timeIntervalSince1970: 500),
        environment: "Sandbox",
        revocationDate: revocationDate,
        isConsumable: true
    )
}

private func makeSponsorshipPurchase(
    transactionId: String = "silver-transaction",
    originalTransactionId: String = "silver-series",
    appAccountToken: UUID? = nil,
    productId: String = "sponsorship.silver.single",
    purchasedAt: Date = Date(timeIntervalSince1970: 500),
    expiresAt: Date? = nil,
    revocationDate: Date? = nil
) -> VerifiedPurchase {
    VerifiedPurchase(
        transactionId: transactionId,
        originalTransactionId: originalTransactionId,
        appAccountToken: appAccountToken,
        productId: productId,
        purchasedAt: purchasedAt,
        expiresAt: expiresAt,
        environment: "Sandbox",
        revocationDate: revocationDate,
        isConsumable: false
    )
}
