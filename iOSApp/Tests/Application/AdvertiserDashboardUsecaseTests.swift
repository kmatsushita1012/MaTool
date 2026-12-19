import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct AdvertiserDashboardUsecaseTests {
    @Test("店舗と祭典を独立して取得する")
    func fetchesStoresAndFestivals() async {
        let store = makeStore()
        let stores = StoreDataFetcherSpy(stores: [store], response: store)
        let festival = AppStateFixture.festival()
        let festivals = FestivalDataFetcherSpy(
            response: FestivalPack(festival: festival, checkpoints: [], hazardSections: []),
            festivalList: [festival]
        )
        let usecase = withDependencies {
            $0[StoreDataFetcherKey.self] = stores
            $0[FestivalDataFetcherKey.self] = festivals
        } operation: {
            AdvertiserDashboardUsecase()
        }

        let result = await usecase()

        #expect(result.stores == .success([store]))
        #expect(result.festivals == .success([festival]))
        #expect(await stores.calls() == [.fetchOwnedStores])
        #expect(await festivals.recordedCalls() == ["fetchAll"])
    }

    @Test("店舗取得失敗時も祭典取得を完了する")
    func keepsFestivalResultWhenStoreLoadFails() async {
        let error = AppError.be(.network("offline"))
        let store = makeStore()
        let stores = StoreDataFetcherSpy(response: store, failure: error)
        let festival = AppStateFixture.festival()
        let festivals = FestivalDataFetcherSpy(
            response: FestivalPack(festival: festival, checkpoints: [], hazardSections: []),
            festivalList: [festival]
        )
        let usecase = withDependencies {
            $0[StoreDataFetcherKey.self] = stores
            $0[FestivalDataFetcherKey.self] = festivals
        } operation: {
            AdvertiserDashboardUsecase()
        }

        let result = await usecase()

        #expect(result.stores == .failure(error))
        #expect(result.festivals == .success([festival]))
        #expect(await festivals.recordedCalls() == ["fetchAll"])
    }

    @Test("祭典取得失敗は店舗成功と分けて返す")
    func keepsIndependentFetchResults() async {
        let store = makeStore()
        let stores = StoreDataFetcherSpy(stores: [store], response: store)
        let festivals = FestivalDataFetcherSpy(
            response: FestivalPack(festival: AppStateFixture.festival(), checkpoints: [], hazardSections: []),
            shouldFail: true
        )
        let usecase = withDependencies {
            $0[StoreDataFetcherKey.self] = stores
            $0[FestivalDataFetcherKey.self] = festivals
        } operation: {
            AdvertiserDashboardUsecase()
        }

        let result = await usecase()

        #expect(result.stores == .success([store]))
        if case .failure = result.festivals {
        } else {
            Issue.record("祭典取得失敗を保持する必要があります")
        }
    }
}

private func makeStore() -> Store {
    Store(
        id: "store", festivalId: "festival", ownerId: "owner",
        purchaseAccountToken: UUID.fixture("00000000-0000-0000-0000-000000000001"),
        name: "Shop", businessHours: "10:00-18:00"
    )
}
