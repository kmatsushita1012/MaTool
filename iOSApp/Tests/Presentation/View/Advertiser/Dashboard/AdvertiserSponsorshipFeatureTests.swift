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
                        id: .platinumAnnual, plan: .platinum, mode: .annual, displayName: "Platinum",
                        displayPrice: "¥5,000")
                ])),
            hasConfirmedSponsorships: true,
            hasLoadedStores: true
        )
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
