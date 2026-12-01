import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct StoreDataFetcherTests {
    @Test("StoreDataFetcherのDependencyValues accessorは注入したFetcherを返す")
    func dependencyAccessorResolvesInjectedFetcher() async throws {
        let store = makeStore()
        let spy = StoreDataFetcherSpy(stores: [store], response: store)
        let result = try await withDependencies {
            $0.storeDataFetcher = spy
        } operation: {
            @Dependency(\.storeDataFetcher) var fetcher
            return try await fetcher.fetchOwnedStores()
        }
        #expect(result == [store])
        #expect(await spy.calls() == [.fetchOwnedStores])
    }

    @Test("広告主店舗一覧は認証付きで取得する")
    func loadsOwnedStoresWithToken() async throws {
        let stores = [makeStore()]
        let client = try RecordingHTTPClientSpy(response: stores)
        let result = try await withDependencies {
            $0[HTTPClientKey.self] = client
            $0.authProvider = tokenProvidingAuthProvider()
        } operation: {
            try await StoreDataFetcher().fetchOwnedStores()
        }

        #expect(result == stores)
        let call = try #require(await client.calls().first)
        #expect(call.path == "/advertisers/me/stores")
        #expect(call.accessToken == "unit-test-access-token")
        #expect(!call.isCache)
    }

    @Test("店舗作成は入力情報を祭典配下の作成APIへ送る")
    func createsStoreWithRequest() async throws {
        let store = makeStore()
        let client = try RecordingHTTPClientSpy(response: store)
        let request = StoreCreateRequest(
            name: "Shop", address: "1-2", coordinate: Coordinate(latitude: 35, longitude: 139),
            businessHours: "10:00-18:00", description: "description"
        )
        let result = try await withDependencies {
            $0[HTTPClientKey.self] = client
            $0.authProvider = tokenProvidingAuthProvider()
        } operation: {
            try await StoreDataFetcher().create(festivalId: "festival", request: request)
        }

        #expect(result == store)
        let call = try #require(await client.calls().first)
        #expect(call.method == "POST")
        #expect(call.path == "/festivals/festival/stores")
        #expect(call.accessToken == "unit-test-access-token")
        let body = try #require(call.body)
        let sentRequest = try JSONDecoder().decode(StoreCreateRequest.self, from: body)
        #expect(sentRequest.name == request.name)
        #expect(sentRequest.address == request.address)
        #expect(sentRequest.coordinate == request.coordinate)
        #expect(sentRequest.businessHours == request.businessHours)
        #expect(sentRequest.description == request.description)
    }

    @Test("店舗更新は店舗IDと認証情報を使う")
    func updatesStore() async throws {
        let store = makeStore()
        let client = try RecordingHTTPClientSpy(response: store)
        let result = try await withDependencies {
            $0[HTTPClientKey.self] = client
            $0.authProvider = tokenProvidingAuthProvider()
        } operation: {
            try await StoreDataFetcher().update(store)
        }

        #expect(result == store)
        let call = try #require(await client.calls().first)
        #expect(call.method == "PUT")
        #expect(call.path == "/stores/store")
        #expect(call.accessToken == "unit-test-access-token")
    }

    @Test("必須トークン取得失敗時はHTTP通信を行わず認証エラーを返す")
    func doesNotRequestWithoutToken() async {
        let client = RecordingHTTPClientSpy(responseJSON: "[]")
        let error = AppError.auth(.unauthorized("expired"))
        var auth = AuthProviderSpy().client
        auth.getTokens = { throw error }

        await #expect(throws: error) {
            try await withDependencies {
                $0[HTTPClientKey.self] = client
                $0.authProvider = auth
            } operation: {
                try await StoreDataFetcher().fetchOwnedStores()
            }
        }
        #expect(await client.calls().isEmpty)
    }
}

private func makeStore() -> Store {
    Store(
        id: "store", festivalId: "festival", ownerId: "owner",
        purchaseAccountToken: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        name: "Shop", businessHours: "10:00-18:00",
        createdAt: Date(timeIntervalSince1970: 1_700_000_000),
        updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
}
