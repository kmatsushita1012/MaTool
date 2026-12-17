import Dependencies
import Testing
@testable import iOSApp

struct DataFetcherTests {
    @Test("全件取得はクエリパラメータを付与しない")
    func allDoesNotAddQuery() {
        #expect(Query.all.queryItems.isEmpty)
    }

    @Test("年度指定は数値として送信する")
    func yearUsesNumericQueryValue() {
        let query = Query.year(2026).queryItems

        #expect(query.count == 1)
        #expect(query["year"] as? Int == 2026)
    }

    @Test("最新年度指定はlatest文字列として送信する")
    func latestUsesLiteralQueryValue() {
        let query = Query.latest.queryItems

        #expect(query.count == 1)
        #expect(query["year"] as? String == "latest")
    }

    @Test("認証トークンの取得に成功するとその値を返す")
    func tokenSuccess() async {
        var auth = AuthProviderSpy().client
        auth.getTokens = { "access-token" }
        let token = await withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
        } operation: {
            await FestivalDataFetcher().getToken()
        }

        #expect(token == "access-token")
    }

    @Test("認証トークンの取得に失敗するとnilを返す")
    func tokenFailureDoesNotThrow() async {
        var auth = AuthProviderSpy().client
        auth.getTokens = { throw SpyInvocationError.unexpected("expired token") }
        let token = await withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
        } operation: {
            await FestivalDataFetcher().getToken()
        }

        #expect(token == nil)
    }

    @Test("必須トークン取得は成功値を返す")
    func requiredTokenSuccess() async throws {
        var auth = AuthProviderSpy().client
        auth.getTokens = { "required-token" }

        let token = try await withDependencies {
            $0.installTestSpies()
            $0.authProvider = auth
        } operation: {
            try await FestivalDataFetcher().getRequiredToken()
        }

        #expect(token == "required-token")
    }

    @Test("必須トークン取得は認証失敗をそのまま投げる")
    func requiredTokenPropagatesFailure() async {
        let error = AppError.auth(.unauthorized("expired"))
        var auth = AuthProviderSpy().client
        auth.getTokens = { throw error }

        await #expect(throws: error) {
            try await withDependencies {
                $0.installTestSpies()
                $0.authProvider = auth
            } operation: {
                try await FestivalDataFetcher().getRequiredToken()
            }
        }
    }
}
