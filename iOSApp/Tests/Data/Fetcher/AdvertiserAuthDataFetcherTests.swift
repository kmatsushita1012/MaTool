import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct AdvertiserAuthDataFetcherTests {
    @Test("広告主登録はメールとパスワードを登録APIへ送る")
    func signUpEncodesCredentials() async throws {
        let client = RecordingHTTPClientSpy(responseJSON: "{}")

        try await withDependencies {
            $0[HTTPClientKey.self] = client
        } operation: {
            try await AdvertiserAuthDataFetcher().signUp(email: "seller@example.com", password: "secret")
        }

        let call = try #require(await client.calls().first)
        #expect(call.method == "POST")
        #expect(call.path == "/advertisers/signup")
        let body = try #require(call.body)
        let request = try JSONDecoder().decode(AdvertiserSignUpRequest.self, from: body)
        #expect(request.email == "seller@example.com")
        #expect(request.password == "secret")
    }

    @Test("登録確認は確認コードを専用APIへ送る")
    func confirmationEncodesCode() async throws {
        let client = RecordingHTTPClientSpy(responseJSON: "{}")

        try await withDependencies {
            $0[HTTPClientKey.self] = client
        } operation: {
            try await AdvertiserAuthDataFetcher().confirmSignUp(email: "seller@example.com", code: "123456")
        }

        let call = try #require(await client.calls().first)
        #expect(call.method == "POST")
        #expect(call.path == "/advertisers/confirm-signup")
        let body = try #require(call.body)
        let request = try JSONDecoder().decode(AdvertiserConfirmSignUpRequest.self, from: body)
        #expect(request.email == "seller@example.com")
        #expect(request.confirmationCode == "123456")
    }

    @Test("HTTP失敗は登録操作から呼び出し元へ伝わる")
    func propagatesHTTPFailure() async {
        let client = RecordingHTTPClientSpy(responseJSON: "{}", shouldFail: true)
        await #expect(throws: RecordingHTTPClientSpy.Failure.requested) {
            try await withDependencies {
                $0[HTTPClientKey.self] = client
            } operation: {
                try await AdvertiserAuthDataFetcher().signUp(email: "seller@example.com", password: "secret")
            }
        }
    }
}
