import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct AdvertiserStoreUsecaseTests {
    @Test("店舗の一覧・作成・更新をFetcherへ委譲する")
    func forwardsStoreOperations() async throws {
        let initial = makeStore(id: "existing")
        let created = makeStore(id: "created", name: "New Shop")
        let fetcher = StoreDataFetcherSpy(stores: [initial], response: created)
        let usecase = withDependencies {
            $0[StoreDataFetcherKey.self] = fetcher
        } operation: {
            AdvertiserStoreUsecase()
        }

        #expect(try await usecase.loadOwnedStores() == [initial])
        #expect(
            try await usecase.create(
                festivalId: "festival", name: "New Shop", address: "1-2",
                coordinate: Coordinate(latitude: 35, longitude: 139),
                businessHours: "10:00-18:00", description: "description"
            ) == created)
        #expect(try await usecase.save(initial) == created)
        #expect(
            await fetcher.calls() == [
                .fetchOwnedStores,
                .create(
                    festivalId: "festival", name: "New Shop", address: "1-2",
                    coordinate: Coordinate(latitude: 35, longitude: 139), businessHours: "10:00-18:00",
                    description: "description"),
                .update("existing"),
            ])
    }

    @Test("Fetcherの失敗は呼び出し元へ伝える")
    func forwardsFetcherFailure() async {
        let error = AppError.be(.network("offline"))
        let fetcher = StoreDataFetcherSpy(response: makeStore(), failure: error)
        let usecase = withDependencies {
            $0[StoreDataFetcherKey.self] = fetcher
        } operation: {
            AdvertiserStoreUsecase()
        }

        await #expect(throws: error) { try await usecase.loadOwnedStores() }
        await #expect(throws: error) {
            try await usecase.create(
                festivalId: "festival", name: "Shop", address: nil, coordinate: nil,
                businessHours: "", description: nil
            )
        }
        await #expect(throws: error) { try await usecase.save(makeStore()) }
        #expect(await fetcher.calls().count == 3)
    }
}

private func makeStore(id: String = "store", name: String = "Shop") -> Store {
    Store(
        id: id, festivalId: "festival", ownerId: "owner",
        purchaseAccountToken: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        name: name, businessHours: "10:00-18:00"
    )
}
