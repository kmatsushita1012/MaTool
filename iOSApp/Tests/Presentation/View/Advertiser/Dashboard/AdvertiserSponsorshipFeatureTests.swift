import ComposableArchitecture
import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct AdvertiserSponsorshipFeatureTests {
    @Test("購入条件は協賛確認・プラン上限・商品・掲載名で判定する")
    func purchaseEligibilityUsesConfirmedAvailabilityAndProduct() {
        var state = makeState(plan: .gold, mode: .single)
        #expect(state.canPurchaseSelectedProduct)

        state.isAvailabilityLoading = true
        #expect(!state.canPurchaseSelectedProduct)
        state.isAvailabilityLoading = false
        state.availability = nil
        #expect(!state.canPurchaseSelectedProduct)
        state.availabilityErrorMessage = "offline"
        #expect(!state.canPurchaseSelectedProduct)
        state.availabilityErrorMessage = nil
        state.availability = SponsorshipAvailabilityResponse(editionId: "", platinumCount: 0)
        #expect(!state.canPurchaseSelectedProduct)

        state.selectedPlan = .platinum
        state.selectedMode = .annual
        state.availability = SponsorshipAvailabilityResponse(editionId: "edition", platinumCount: 19)
        #expect(state.canPurchaseSelectedProduct)

        state.availability = SponsorshipAvailabilityResponse(editionId: "edition", platinumCount: 20)
        #expect(!state.canPurchaseSelectedProduct)
        state.availability = nil
        #expect(!state.canPurchaseSelectedProduct)

        state.availability = SponsorshipAvailabilityResponse(editionId: "edition", platinumCount: 0)
        state.hasConfirmedSponsorships = false
        #expect(!state.canPurchaseSelectedProduct)
        state.hasConfirmedSponsorships = true
        state.sponsorships = [sponsorship()]
        #expect(!state.canPurchaseSelectedProduct)
    }

    @Test("別祭典の同一プラン年額契約は年額を無効化し当年度購入を許可する")
    @MainActor
    func activeAnnualContractAtAnotherFestivalAllowsOnlySinglePurchase() async {
        var state = makeState(plan: .gold, mode: .annual)
        state.activeAnnualContracts = nil
        state.isAnnualContractLoading = true
        let store = TestStore(initialState: state) {
            AdvertiserSponsorshipFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        let contract = SponsorshipAnnualContractSnapshot(
            productID: SponsorshipProductID.goldAnnual.rawValue,
            festivalId: "another-festival",
            expirationDate: .distantFuture,
            revocationDate: nil
        )

        await store.send(.modeSelected(.annual))
        await store.send(.annualContractsReceived(.success([contract]))) {
            $0.isAnnualContractLoading = false
            $0.annualContractErrorMessage = nil
            $0.activeAnnualContracts = [contract]
            $0.selectedMode = .single
        }

        #expect(!store.state.canSelectAnnualPurchaseMode)
        #expect(store.state.annualContractMessage?.contains("別の祭典") == true)
        #expect(store.state.canPurchaseSelectedProduct)
        await store.finish()
    }

    @Test("年額契約が未確認なら年額を選べず当年度購入は可能")
    @MainActor
    func annualContractFailureKeepsAnnualPurchaseDisabled() async {
        var state = makeState(plan: .gold, mode: .annual)
        state.activeAnnualContracts = nil
        state.isAnnualContractLoading = true
        let store = TestStore(initialState: state) {
            AdvertiserSponsorshipFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
        let error = AppError.be(.network("offline"))

        await store.send(.annualContractsReceived(.failure(error))) {
            $0.isAnnualContractLoading = false
            $0.annualContractErrorMessage = error.message
            $0.activeAnnualContracts = nil
            $0.selectedMode = .single
        }

        #expect(!store.state.canSelectAnnualPurchaseMode)
        #expect(store.state.annualContractMessage?.contains("再試行") == true)
        #expect(store.state.canPurchaseSelectedProduct)
        await store.finish()
    }

    @Test("購入価格エラーから商品カタログを再取得できる")
    @MainActor
    func retriesProductCatalogAfterFailure() async {
        let product = SponsorshipProduct(
            id: .goldSingle, plan: .gold, mode: .single, displayName: "Gold", displayPrice: "¥1,000"
        )
        let state = makeState(plan: .gold, mode: .single)
        state.$productCatalog.withLock {
            $0.products = []
            $0.errorMessage = "offline"
            $0.hasAttemptedLoad = true
        }
        let usecase = SponsorshipUsecaseSpy(products: [product])
        let store = TestStore(initialState: state) {
            AdvertiserSponsorshipFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.sponsorshipUsecase = usecase
        }

        await store.send(.retryProductsTapped) {
            $0.$productCatalog.withLock {
                $0.hasAttemptedLoad = true
                $0.isLoading = true
                $0.errorMessage = nil
            }
        }
        await store.receive(.productsReceived(.success([product]))) {
            $0.$productCatalog.withLock {
                $0.products = [product]
                $0.errorMessage = nil
                $0.isLoading = false
            }
        }

        #expect(store.state.canPurchaseSelectedProduct)
        #expect(await usecase.productLoadCount == 1)
        await store.finish()
    }

    @Test("購入完了は対象年度が一致した場合だけ資格再取得の対象になる")
    func completionMatchesExactEntitlementContext() {
        let purchase = PurchaseResult(
            transactionId: "transaction",
            sponsorship: Sponsorship(
                id: "sponsorship", editionId: "edition", name: "地域商店", plan: .gold, grantedAt: .now
            )
        )
        let completion = AdvertiserSponsorshipCompletion(result: .purchase("festival", .completed(purchase)))
        let matchingContext = SponsorshipEntitlementContext(
            sessionId: UUID(), festivalId: "festival", editionId: "edition", userRole: .advertiser("owner")
        )
        let differentFestival = SponsorshipEntitlementContext(
            sessionId: matchingContext.sessionId,
            festivalId: "another-festival",
            editionId: "edition",
            userRole: matchingContext.userRole
        )
        let differentEdition = SponsorshipEntitlementContext(
            sessionId: matchingContext.sessionId,
            festivalId: "festival",
            editionId: "next-edition",
            userRole: matchingContext.userRole
        )

        #expect(completion.didChangeSponsorship)
        #expect(completion.refreshesEntitlement(for: matchingContext))
        #expect(!completion.refreshesEntitlement(for: differentFestival))
        #expect(!completion.refreshesEntitlement(for: differentEdition))
        #expect(!AdvertiserSponsorshipCompletion(result: .purchase("festival", .pending)).didChangeSponsorship)
        #expect(!AdvertiserSponsorshipCompletion(result: .restore(.cancelled)).didChangeSponsorship)

        let revokedPurchase = AdvertiserSponsorshipCompletion(
            result: .purchase("festival", .revoked(transactionId: "revoked"))
        )
        #expect(revokedPurchase.didChangeSponsorship)
        #expect(revokedPurchase.refreshesEntitlement(for: matchingContext))
        #expect(!revokedPurchase.refreshesEntitlement(for: differentFestival))

        let revokedRestore = AdvertiserSponsorshipCompletion(
            result: .restore(.restored([.revoked(transactionId: "revoked")]))
        )
        #expect(revokedRestore.didChangeSponsorship)
        #expect(revokedRestore.refreshesEntitlement(for: matchingContext))
    }

    @Test("広告主協賛Spyは期待結果を明示し呼び出しを記録する")
    func advertiserSponsorshipSpyRequiresExpectedResult() async {
        let expected = [sponsorship()]
        let configuredSpy = SponsorshipUsecaseSpy(advertiserSponsorships: expected)
        do {
            #expect(try await configuredSpy.loadAdvertiserSponsorships() == expected)
        } catch {
            Issue.record("設定済みの協賛一覧を返せませんでした: \(error)")
        }
        #expect(await configuredSpy.recorded == [.advertiserSponsorships])

        let unconfiguredSpy = SponsorshipUsecaseSpy()
        do {
            _ = try await unconfiguredSpy.loadAdvertiserSponsorships()
            Issue.record("未設定Spyが暗黙の結果を返しました")
        } catch is SpyInvocationError {
        } catch {
            Issue.record("予期しないエラー型です: \(error)")
        }
        #expect(await unconfiguredSpy.recorded == [.advertiserSponsorships])
    }

    @Test("Platinum満席では購入処理を開始しない")
    @MainActor
    func doesNotStartPurchaseWhenPlatinumIsFull() async {
        var state = makeState(plan: .platinum, mode: .annual)
        state.availability = SponsorshipAvailabilityResponse(editionId: "edition", platinumCount: 20)
        let store = TestStore(initialState: state) {
            AdvertiserSponsorshipFeature()
        } withDependencies: {
            $0.installTestSpies()
        }

        await store.send(.purchaseTapped)
        #expect(!store.state.isPurchasing)
        await store.finish()
    }

    private func makeState(
        plan: SponsorshipPlan,
        mode: SponsorshipPurchaseMode
    ) -> AdvertiserSponsorshipFeature.State {
        var state = AdvertiserSponsorshipFeature.State(
            festivals: [
                Festival(
                    id: "festival", name: "Festival", subname: "Festival",
                    base: Coordinate(latitude: 35, longitude: 139))
            ],
            initialFestivalId: "festival",
            userRole: .advertiser("owner"),
            appState: Shared<AppState?>(value: nil),
            productCatalog: Shared(
                value: SponsorshipProductCatalog(products: [
                    SponsorshipProduct(
                        id: .goldSingle, plan: .gold, mode: .single, displayName: "Gold", displayPrice: "¥1,000"),
                    SponsorshipProduct(
                        id: .goldAnnual, plan: .gold, mode: .annual, displayName: "Gold Annual", displayPrice: "¥8,000"),
                    SponsorshipProduct(
                        id: .platinumSingle, plan: .platinum, mode: .single, displayName: "Platinum",
                        displayPrice: "¥3,000"),
                    SponsorshipProduct(
                        id: .platinumAnnual, plan: .platinum, mode: .annual, displayName: "Platinum",
                        displayPrice: "¥5,000")
                ])),
            editions: [Edition(id: "edition", festivalId: "festival", year: 2026)],
            hasConfirmedSponsorships: true,
            hasLoadedStores: true
        )
        state.availability = SponsorshipAvailabilityResponse(editionId: "edition", platinumCount: 0)
        state.activeAnnualContracts = []
        state.selectedPlan = plan
        state.selectedMode = mode
        state.name = "地域商店"
        return state
    }

    private func sponsorship() -> AdvertiserSponsorship {
        AdvertiserSponsorship(
            festivalId: "festival",
            sponsorship: Sponsorship(
                id: "sponsorship", editionId: "edition", name: "地域商店", plan: .gold, grantedAt: .now
            )
        )
    }
}
