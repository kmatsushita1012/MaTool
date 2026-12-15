import Dependencies
import Shared

struct AdvertiserDashboardPreparation: Equatable {
    let stores: AppResult<[Store]>
    let festivals: AppResult<[Festival]>
}

protocol AdvertiserDashboardUsecaseProtocol: Sendable {
    func callAsFunction() async -> AdvertiserDashboardPreparation
}

struct AdvertiserDashboardUsecase: AdvertiserDashboardUsecaseProtocol {
    @Dependency(StoreDataFetcherKey.self) private var storeDataFetcher
    @Dependency(FestivalDataFetcherKey.self) private var festivalDataFetcher
    @Dependency(\.storeKitClient) private var storeKitClient
    @Dependency(CreditDataFetcherKey.self) private var creditDataFetcher
    @Dependency(\.values) private var values

    func callAsFunction() async -> AdvertiserDashboardPreparation {
        async let storesTask: AppResult<[Store]> = task {
            try await storeDataFetcher.fetchOwnedStores()
        }
        async let festivalsTask: AppResult<[Festival]> = task {
            try await festivalDataFetcher.fetchAll()
        }
        let (stores, festivals) = await (storesTask, festivalsTask)

        if case .success(let stores) = stores {
            await recoverUnfinishedStoreCreditPurchases(
                for: stores,
                storeKitClient: storeKitClient,
                creditDataFetcher: creditDataFetcher,
                legacyProductIDs: Set(
                    [
                        values.storeCreditProductId500,
                        values.storeCreditProductId1000,
                    ].compactMap { $0 })
            )
        }

        return AdvertiserDashboardPreparation(stores: stores, festivals: festivals)
    }
}

extension DependencyValues {
    var advertiserDashboardUsecase: any AdvertiserDashboardUsecaseProtocol {
        get { self[AdvertiserDashboardUsecaseKey.self] }
        set { self[AdvertiserDashboardUsecaseKey.self] = newValue }
    }
}

enum AdvertiserDashboardUsecaseKey: DependencyKey {
    static let liveValue: any AdvertiserDashboardUsecaseProtocol = AdvertiserDashboardUsecase()
}
