import ComposableArchitecture
import Shared
import Testing
@testable import iOSApp

struct AdvertiserAuthFeatureTests {
    @Test("入力変更で既存エラーを消し、認証成功後にLoadingを解除する")
    @MainActor
    func signInClearsErrorAndForwardsCredentials() async {
        let spy = AdvertiserAuthUsecaseSpy()
        var initial = AdvertiserAuthFeature.State()
        initial.email = "owner@example.com"
        initial.password = "secret"
        initial.errorMessage = "previous error"
        let store = TestStore(initialState: initial) {
            AdvertiserAuthFeature()
        } withDependencies: {
            $0.advertiserAuthUsecase = spy
        }

        await store.send(.binding(.set(\.email, "owner@example.com"))) {
            $0.errorMessage = nil
        }
        await store.send(.signInTapped) { $0.isLoading = true }
        await store.receive(.received(.success(.advertiser("owner")))) {
            $0.isLoading = false
        }
        #expect(await spy.calls() == [.signIn("owner@example.com", "secret")])
        await store.finish()
    }

    @Test("認証中の再タップを無視し、失敗理由を表示する")
    @MainActor
    func signInGuardAndFailure() async {
        let spy = AdvertiserAuthUsecaseSpy()
        var initial = AdvertiserAuthFeature.State()
        initial.isLoading = true
        let store = TestStore(initialState: initial) {
            AdvertiserAuthFeature()
        } withDependencies: {
            $0.advertiserAuthUsecase = spy
        }
        store.exhaustivity = .off

        await store.send(.signInTapped)
        #expect(await spy.calls().isEmpty)
        let error = AppError.auth(.unauthorized("invalid credentials"))
        await store.send(.received(.failure(error))) {
            $0.isLoading = false
            $0.errorMessage = error.message
        }
        await store.finish()
    }

    @Test("新規登録とパスワード再設定の画面を開き、再設定完了で戻る")
    @MainActor
    func opensSignupAndResetPasswordDestinations() async {
        var initial = AdvertiserAuthFeature.State()
        initial.email = "owner@example.com"
        let store = TestStore(initialState: initial) {
            AdvertiserAuthFeature()
        }
        store.exhaustivity = .off

        await store.send(.signUpTapped)
        #expect(store.state.destination?.signUp != nil)
        await store.send(.resetPasswordTapped)
        #expect(store.state.destination?.resetPassword?.username == "owner@example.com")
        await store.send(.destination(.presented(.resetPassword(.confirmResetReceived(.success))))) {
            $0.destination = nil
        }
        await store.finish()
    }

    #if DEBUG
        @Test("広告主デバッグログインは入力欄を使わず既存認証を実行する")
        @MainActor
        func debugSignInUsesAdvertiserAuthWithoutFillingFields() async {
            let spy = AdvertiserAuthUsecaseSpy()
            let credentials = DebugLoginCredentials(
                advertiserID: "advertiser@example.com",
                advertiserPassword: "test-password"
            )
            let store = TestStore(initialState: AdvertiserAuthFeature.State()) {
                AdvertiserAuthFeature()
            } withDependencies: {
                $0.advertiserAuthUsecase = spy
                $0.debugLoginCredentials = credentials
            }

            await store.send(.debugSignInTapped) {
                $0.isLoading = true
            }
            await store.receive(.received(.success(.advertiser("owner")))) {
                $0.isLoading = false
            }
            #expect(store.state.email.isEmpty)
            #expect(store.state.password.isEmpty)
            #expect(await spy.calls() == [.signIn("advertiser@example.com", "test-password")])
            await store.finish()
        }
    #endif
}
