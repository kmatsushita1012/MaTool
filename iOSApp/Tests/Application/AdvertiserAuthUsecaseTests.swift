import Dependencies
import Shared
import Testing
@testable import iOSApp

struct AdvertiserAuthUsecaseTests {
    @Test("登録確認前の登録要求は空白を除いたメールを送る")
    func signUpNormalizesEmail() async throws {
        let fetcher = AdvertiserAuthDataFetcherSpy()
        let usecase = withDependencies {
            $0.advertiserAuthDataFetcher = fetcher
        } operation: {
            AdvertiserAuthUsecase()
        }

        let result = try await usecase.signUp(email: "  seller@example.com\n", password: "secret")

        #expect(result == .confirmationRequired)
        #expect(await fetcher.calls() == [.signUp(email: "seller@example.com", password: "secret")])
    }

    @Test("確認コード送信後は正規化したメールで広告主ログインする")
    func confirmationSignsInAsAdvertiser() async throws {
        let fetcher = AdvertiserAuthDataFetcherSpy()
        let auth = AdvertiserAuthProviderSpy()
        let usecase = withDependencies {
            $0.advertiserAuthDataFetcher = fetcher
            $0.authProvider = auth.client
        } operation: {
            AdvertiserAuthUsecase()
        }

        let role = try await usecase.confirmSignUp(
            email: " seller@example.com ", password: "secret", code: "123456"
        )

        #expect(role == .advertiser("owner"))
        #expect(await fetcher.calls() == [.confirm(email: "seller@example.com", code: "123456")])
        #expect(await auth.signInCalls().map { $0.0 } == ["seller@example.com"])
        #expect(await auth.roleCallCount() == 1)
        #expect(await auth.signOutCallCount() == 0)
    }

    @Test("一時パスワードの更新要求は広告主ログイン拒否として返す")
    func rejectsNewPasswordChallenge() async {
        let auth = AdvertiserAuthProviderSpy(signInResponse: .newPasswordRequired)
        let usecase = withDependencies {
            $0.authProvider = auth.client
        } operation: {
            AdvertiserAuthUsecase()
        }

        await #expect(throws: AppError.auth(.unauthorized("広告主アカウントでログインしてください。"))) {
            try await usecase.signIn(email: "seller@example.com", password: "secret")
        }
        #expect(await auth.roleCallCount() == 0)
        #expect(await auth.signOutCallCount() == 0)
    }

    @Test("ロール取得に失敗したらセッションを終了して元のエラーを返す")
    func signsOutAfterRoleLookupFailure() async {
        let error = AppError.auth(.network("offline"))
        let auth = AdvertiserAuthProviderSpy(roleResult: .failure(error))
        let usecase = withDependencies {
            $0.authProvider = auth.client
        } operation: {
            AdvertiserAuthUsecase()
        }

        await #expect(throws: error) {
            try await usecase.signIn(email: "seller@example.com", password: "secret")
        }
        #expect(await auth.signOutCallCount() == 1)
    }

    @Test("広告主以外のロールはセッションを終了して拒否する")
    func signsOutNonAdvertiser() async {
        let auth = AdvertiserAuthProviderSpy(roleResult: .success(.headquarter("region")))
        let usecase = withDependencies {
            $0.authProvider = auth.client
        } operation: {
            AdvertiserAuthUsecase()
        }

        await #expect(throws: AppError.auth(.forbidden("広告主アカウントでログインしてください。"))) {
            try await usecase.signIn(email: "seller@example.com", password: "secret")
        }
        #expect(await auth.signOutCallCount() == 1)
    }
}
