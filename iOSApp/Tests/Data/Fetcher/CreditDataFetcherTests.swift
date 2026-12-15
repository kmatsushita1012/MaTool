import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct CreditDataFetcherTests {
    @Test("CreditDataFetcherのDependencyValues accessorは注入したFetcherを返す")
    func dependencyAccessorResolvesInjectedFetcher() async throws {
        let account = CreditAccount(storeId: "store", balance: 125)
        let spy = CreditDataFetcherSpy(balance: account)
        let result = try await withDependencies {
            $0.creditDataFetcher = spy
        } operation: {
            @Dependency(\.creditDataFetcher) var fetcher
            return try await fetcher.fetchBalance(storeId: "store")
        }
        #expect(result == account)
        #expect(await spy.calls() == [.balance("store")])
    }

    @Test("残高は認証付き・キャッシュなしで取得する")
    func fetchBalanceUsesAuthenticatedRequest() async throws {
        let account = CreditAccount(storeId: "store", balance: 300)
        let client = try RecordingHTTPClientSpy(response: account)
        let result = try await withDependencies {
            $0[HTTPClientKey.self] = client
            $0.authProvider = tokenProvidingAuthProvider()
        } operation: {
            try await CreditDataFetcher().fetchBalance(storeId: "store")
        }

        #expect(result == account)
        let call = try #require(await client.calls().first)
        #expect(call.path == "/stores/store/credits")
        #expect(call.method == "GET")
        #expect(call.accessToken == "unit-test-access-token")
        #expect(!call.isCache)
    }

    @Test("購入履歴は店舗単位で認証付き取得を行う")
    func fetchHistoryUsesStorePath() async throws {
        let history = [
            PurchaseHistoryItem(
                transactionId: "tx", productId: "credit-500", creditedAmount: 500, purchasedAt: .distantPast)
        ]
        let client = try RecordingHTTPClientSpy(response: history)
        let result = try await withDependencies {
            $0[HTTPClientKey.self] = client
            $0.authProvider = tokenProvidingAuthProvider()
        } operation: {
            try await CreditDataFetcher().fetchHistory(storeId: "store")
        }

        #expect(result == history)
        let call = try #require(await client.calls().first)
        #expect(call.path == "/stores/store/purchases")
        #expect(call.accessToken == "unit-test-access-token")
        #expect(!call.isCache)
    }

    @Test("購入取引の請求は署名済み情報を認証付きで送信する")
    func claimEncodesSignedTransaction() async throws {
        let purchase = PurchaseResult(transactionId: "tx", creditedAmount: 500, balance: 500)
        let client = try RecordingHTTPClientSpy(response: purchase)
        let result = try await withDependencies {
            $0[HTTPClientKey.self] = client
            $0.authProvider = tokenProvidingAuthProvider()
        } operation: {
            try await CreditDataFetcher().claim(storeId: "store", signedTransactionInfo: "jws")
        }

        #expect(result == purchase)
        let call = try #require(await client.calls().first)
        #expect(call.path == "/stores/store/purchases")
        #expect(call.method == "POST")
        #expect(call.accessToken == "unit-test-access-token")
        let body = try #require(call.body)
        #expect(try JSONDecoder().decode(PurchaseClaimRequest.self, from: body).signedTransactionInfo == "jws")
    }

    @Test("トークン取得失敗時も残高照会はnilトークンで実行しHTTPエラーを伝える")
    func optionalTokenFailureDoesNotHideHTTPFailure() async {
        let client = RecordingHTTPClientSpy(responseJSON: "{}", shouldFail: true)
        var auth = AuthProviderSpy().client
        auth.getTokens = { throw SpyInvocationError.unexpected("expired") }

        await #expect(throws: RecordingHTTPClientSpy.Failure.requested) {
            try await withDependencies {
                $0[HTTPClientKey.self] = client
                $0.authProvider = auth
            } operation: {
                try await CreditDataFetcher().fetchBalance(storeId: "store")
            }
        }
        #expect(await client.calls().first?.accessToken == nil)
    }
}
