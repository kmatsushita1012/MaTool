import ComposableArchitecture
import Foundation
import Shared
import Testing
@testable import iOSApp

struct SponsorshipPurchaseHistoryFeatureTests {
    @Test("購入履歴を新しい購入順に並べる")
    @MainActor
    func sortsHistoryByPurchaseDate() async {
        let earlier = purchase(id: "earlier", date: Date(timeIntervalSince1970: 1))
        let later = purchase(id: "later", date: Date(timeIntervalSince1970: 2))
        let store = makeTestStore(history: [])

        await store.send(.historyReceived(.success([earlier, later]))) {
            $0.isLoading = false
            $0.hasLoaded = true
            $0.errorMessage = nil
            $0.history = [later, earlier]
        }
        await store.finish()
    }

    @Test("取得失敗は画面内の再試行状態として保持する")
    @MainActor
    func keepsHistoryFailureForRetry() async {
        let error = AppError.be(.network("offline"))
        var initial = makeState(history: [])
        initial.isLoading = true
        let store = TestStore(initialState: initial) {
            SponsorshipPurchaseHistoryFeature()
        } withDependencies: {
            $0.installTestSpies()
        }

        await store.send(.historyReceived(.failure(error))) {
            $0.isLoading = false
            $0.hasLoaded = false
            $0.errorMessage = error.message
        }
        #expect(store.state.errorMessage == error.message)
        await store.finish()
    }

    private func makeTestStore(
        history: [PurchaseHistoryItem]
    ) -> TestStore<SponsorshipPurchaseHistoryFeature.State, SponsorshipPurchaseHistoryFeature.Action> {
        TestStore(initialState: makeState(history: history)) {
            SponsorshipPurchaseHistoryFeature()
        } withDependencies: {
            $0.installTestSpies()
        }
    }

    private func makeState(history: [PurchaseHistoryItem]) -> SponsorshipPurchaseHistoryFeature.State {
        SponsorshipPurchaseHistoryFeature.State(
            festivals: [
                Festival(
                    id: "festival", name: "Festival", subname: "Festival",
                    base: Coordinate(latitude: 35, longitude: 139))
            ],
            editions: [Edition(id: "edition", festivalId: "festival", year: 2026)],
            history: history
        )
    }

    private func purchase(id: String, date: Date) -> PurchaseHistoryItem {
        PurchaseHistoryItem(
            transactionId: id,
            productId: SponsorshipProductID.goldSingle.rawValue,
            purchasedAt: date,
            plan: .gold,
            festivalId: "festival",
            editionId: "edition"
        )
    }
}
