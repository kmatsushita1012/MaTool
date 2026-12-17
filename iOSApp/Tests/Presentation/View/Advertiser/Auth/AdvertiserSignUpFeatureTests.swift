import ComposableArchitecture
import Shared
import Testing
@testable import iOSApp

struct AdvertiserSignUpFeatureTests {
    @Test("登録入力の各不足と不一致を検出してAPIを呼ばない")
    @MainActor
    func validatesSignupFields() async {
        let spy = AdvertiserAuthUsecaseSpy()
        let store = TestStore(initialState: AdvertiserSignUpFeature.State()) {
            AdvertiserSignUpFeature()
        } withDependencies: {
            $0.advertiserAuthUsecase = spy
        }

        await store.send(.signUpTapped) {
            $0.errorMessage = "メールアドレスを入力してください。"
        }
        await store.send(.binding(.set(\.email, "owner@example.com"))) {
            $0.email = "owner@example.com"
            $0.errorMessage = nil
        }
        await store.send(.signUpTapped) {
            $0.errorMessage = "パスワードを入力してください。"
        }
        await store.send(.binding(.set(\.password, "secret"))) {
            $0.password = "secret"
            $0.errorMessage = nil
        }
        await store.send(.signUpTapped) {
            $0.errorMessage = "パスワード（確認用）を入力してください。"
        }
        await store.send(.binding(.set(\.passwordConfirmation, "different"))) {
            $0.passwordConfirmation = "different"
            $0.errorMessage = nil
        }
        await store.send(.signUpTapped) {
            $0.errorMessage = "パスワードが一致しません"
        }
        #expect(await spy.calls().isEmpty)
        await store.finish()
    }

    @Test("登録要求後は確認入力へ進み、空のエラー本文は案内文へ置き換える")
    @MainActor
    func signupResultAndEmptyFailureFallback() async {
        let spy = AdvertiserAuthUsecaseSpy()
        var initial = AdvertiserSignUpFeature.State()
        initial.email = " owner@example.com "
        initial.password = "secret"
        initial.passwordConfirmation = "secret"
        let store = TestStore(initialState: initial) {
            AdvertiserSignUpFeature()
        } withDependencies: {
            $0.advertiserAuthUsecase = spy
        }

        await store.send(.signUpTapped) {
            $0.isLoading = true
            $0.errorMessage = nil
        }
        await store.receive(.received(.success(.confirmationRequired))) {
            $0.isLoading = false
            $0.isAwaitingConfirmation = true
            $0.passwordConfirmation = ""
        }
        #expect(await spy.calls() == [.signUp(" owner@example.com ", "secret")])

        let fallback = AppError.be(.network(""))
        await store.send(.received(.failure(fallback))) {
            $0.isLoading = false
            $0.errorMessage = "アカウントを作成できませんでした。入力内容を確認してください。"
        }
        await store.send(.received(.success(.signedIn(.advertiser("owner")))))
        await store.finish()
    }

    @Test("確認コードを登録UseCaseへ渡し、結果と失敗を表示する")
    @MainActor
    func confirmsSignupAndDisplaysFailure() async {
        let error = AppError.be(.forbidden("確認コードが違います"))
        let spy = AdvertiserAuthUsecaseSpy(confirmResult: .failure(error))
        var initial = AdvertiserSignUpFeature.State()
        initial.email = "owner@example.com"
        initial.password = "secret"
        initial.confirmationCode = "123456"
        initial.isAwaitingConfirmation = true
        let store = TestStore(initialState: initial) {
            AdvertiserSignUpFeature()
        } withDependencies: {
            $0.advertiserAuthUsecase = spy
        }
        store.exhaustivity = .off

        await store.send(.confirmationTapped) {
            $0.isLoading = true
            $0.errorMessage = nil
        }
        await store.receive(.received(.failure(error))) {
            $0.isLoading = false
            $0.errorMessage = error.message
        }
        #expect(await spy.calls() == [.confirmSignUp("owner@example.com", "secret", "123456")])
        await store.finish()
    }

    @Test("確認中の重複タップを無視し、登録UseCaseの通常エラー本文を表示する")
    @MainActor
    func busyConfirmationAndRegularFailure() async {
        let spy = AdvertiserAuthUsecaseSpy()
        var initial = AdvertiserSignUpFeature.State()
        initial.isLoading = true
        initial.errorMessage = "old"
        let store = TestStore(initialState: initial) {
            AdvertiserSignUpFeature()
        } withDependencies: {
            $0.advertiserAuthUsecase = spy
        }
        store.exhaustivity = .off

        await store.send(.confirmationTapped)
        #expect(await spy.calls().isEmpty)
        let error = AppError.be(.network("offline"))
        await store.send(.received(.failure(error))) {
            $0.isLoading = false
            $0.errorMessage = error.message
        }
        await store.finish()
    }
}
