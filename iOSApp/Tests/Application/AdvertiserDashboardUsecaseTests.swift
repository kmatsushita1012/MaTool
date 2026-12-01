import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct AdvertiserDashboardUsecaseTests {
    @Test("店舗取得成功時は未完了購入を復旧し両方の結果を返す")
    func recoversTransactionsForLoadedStores() async {
        let store = makeStore()
        let stores = StoreDataFetcherSpy(stores: [store], response: store)
        let festival = AppStateFixture.festival()
        let festivals = FestivalDataFetcherSpy(
            response: FestivalPack(festival: festival, checkpoints: [], hazardSections: []),
            festivalList: [festival]
        )
        let storeKit = StoreKitClientSpy()
        let credit = CreditDataFetcherSpy(balance: CreditAccount(storeId: store.id, balance: 0))
        let usecase = withDependencies {
            $0[StoreDataFetcherKey.self] = stores
            $0[FestivalDataFetcherKey.self] = festivals
            $0[StoreKitClientKey.self] = storeKit
            $0[CreditDataFetcherKey.self] = credit
        } operation: {
            AdvertiserDashboardUsecase()
        }

        let result = await usecase()

        #expect(result.stores == .success([store]))
        #expect(result.festivals == .success([festival]))
        #expect(await stores.calls() == [.fetchOwnedStores])
        #expect(await festivals.recordedCalls() == ["fetchAll"])
        #expect(await storeKit.finishedTransactionIDs.isEmpty)
    }

    @Test("店舗取得失敗時も祭典取得を完了し購入復旧を呼ばない")
    func doesNotRecoverWhenStoreLoadFails() async {
        let error = AppError.be(.network("offline"))
        let store = makeStore()
        let stores = StoreDataFetcherSpy(response: store, failure: error)
        let festival = AppStateFixture.festival()
        let festivals = FestivalDataFetcherSpy(
            response: FestivalPack(festival: festival, checkpoints: [], hazardSections: []),
            festivalList: [festival]
        )
        let storeKit = StoreKitClientSpy()
        let usecase = withDependencies {
            $0[StoreDataFetcherKey.self] = stores
            $0[FestivalDataFetcherKey.self] = festivals
            $0[StoreKitClientKey.self] = storeKit
            $0[CreditDataFetcherKey.self] = CreditDataFetcherSpy(balance: CreditAccount(storeId: store.id, balance: 0))
        } operation: {
            AdvertiserDashboardUsecase()
        }

        let result = await usecase()

        #expect(result.stores == .failure(error))
        #expect(result.festivals == .success([festival]))
        #expect(await festivals.recordedCalls() == ["fetchAll"])
        #expect(await storeKit.finishedTransactionIDs.isEmpty)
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
            $0[StoreKitClientKey.self] = StoreKitClientSpy()
            $0[CreditDataFetcherKey.self] = CreditDataFetcherSpy(balance: CreditAccount(storeId: store.id, balance: 0))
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
        purchaseAccountToken: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        name: "Shop", businessHours: "10:00-18:00"
    )
}
