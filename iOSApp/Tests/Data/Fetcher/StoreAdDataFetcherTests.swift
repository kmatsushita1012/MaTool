import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct StoreAdDataFetcherTests {
    @Test("StoreAdDataFetcherのDependencyValues accessorは注入したFetcherを返す")
    func dependencyAccessorResolvesInjectedFetcher() async throws {
        let candidate = makeCandidate()
        let spy = StoreAdDataFetcherSpy(candidate: candidate)
        let result = try await withDependencies {
            $0.storeAdDataFetcher = spy
        } operation: {
            @Dependency(\.storeAdDataFetcher) var fetcher
            return try await fetcher.nextBanner(festivalId: "festival")
        }
        #expect(result == candidate)
        #expect(await spy.requestedFestivalIDs == ["festival"])
    }

    @Test("バナー候補は公開APIからキャッシュなしで取得する")
    func nextBannerRequestsFestivalPlacement() async throws {
        let candidate = makeCandidate()
        let client = try RecordingHTTPClientSpy(response: candidate)
        let result = try await withDependencies {
            $0[HTTPClientKey.self] = client
        } operation: {
            try await StoreAdDataFetcher().nextBanner(festivalId: candidate.festivalId)
        }

        #expect(result == candidate)
        let call = try #require(await client.calls().first)
        #expect(call.path == "/festivals/festival/advertisements/next")
        #expect(call.query == ["placement": "banner"])
        #expect(call.accessToken == nil)
        #expect(!call.isCache)
    }

    @Test("候補がない応答はnilとして返す")
    func returnsNoCandidate() async throws {
        let client = RecordingHTTPClientSpy(responseJSON: "null")
        let result = try await withDependencies {
            $0[HTTPClientKey.self] = client
        } operation: {
            try await StoreAdDataFetcher().nextBanner(festivalId: "festival")
        }
        #expect(result == nil)
    }

    @Test("表示報告は広告表示APIへIDとtokenを送る")
    func reportsImpression() async throws {
        let client = RecordingHTTPClientSpy(responseJSON: "{}")
        let request = ImpressionReportRequest(impressionId: "impression", impressionToken: "token")

        try await withDependencies {
            $0[HTTPClientKey.self] = client
        } operation: {
            try await StoreAdDataFetcher().reportImpression(request)
        }

        let call = try #require(await client.calls().first)
        #expect(call.path == "/advertisements/impressions")
        #expect(call.method == "POST")
        #expect(call.accessToken == nil)
        let body = try #require(call.body)
        let sentRequest = try JSONDecoder().decode(ImpressionReportRequest.self, from: body)
        #expect(sentRequest == request)
    }

    @Test("広告通信エラーは呼び出し元へ伝える")
    func propagatesHTTPError() async {
        let client = RecordingHTTPClientSpy(responseJSON: "{}", shouldFail: true)
        await #expect(throws: RecordingHTTPClientSpy.Failure.requested) {
            try await withDependencies {
                $0[HTTPClientKey.self] = client
            } operation: {
                try await StoreAdDataFetcher().nextBanner(festivalId: "festival")
            }
        }
    }
}

private func makeCandidate() -> AdCandidate {
    AdCandidate(
        storeId: "store", festivalId: "festival", editionId: "edition", placement: .banner,
        imagePath: "https://images.example/banner.jpg", updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
        impressionId: "impression", impressionToken: "token"
    )
}
