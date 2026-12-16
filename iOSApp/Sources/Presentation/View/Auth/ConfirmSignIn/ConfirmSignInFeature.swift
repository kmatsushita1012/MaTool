//
//  ConfirmSignInFeature.swift
//  MaTool
//
//  Created by 松下和也 on 2025/05/21.
//

import ComposableArchitecture
import Shared

private enum ConfirmSignInCancellationID {
    case submit
}

@Reducer
struct ConfirmSignInFeature {

    @ObservableState
    struct State: Equatable {
        var password1: String = ""
        var password2: String = ""
        var isLoading: Bool = false
        @Shared fileprivate var appState: AppState?
        @Presents var alert: AlertFeature.State? = nil

        init(appState: Shared<AppState?> = Shared(value: nil)) {
            self._appState = appState
        }
    }

    @CasePathable
    enum Action: Equatable, BindableAction {
        case binding(BindingAction<State>)
        case submitTapped
        case dismissTapped
        case received(AppResult<ConfirmSignInState>)
        case alert(PresentationAction<AlertFeature.Action>)
    }

    @Dependency(ConfirmSignInUseCaseKey.self) var confirmSignInUseCase

    var body: some ReducerOf<ConfirmSignInFeature> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                return .none
            case .submitTapped:
                if state.password1 != state.password2 {
                    state.alert = AlertFeature.error("パスワードが一致しません。")
                    return .none
                } else if !PasswordPolicy.isValid(state.password1) {
                    state.alert = AlertFeature.error(
                        "パスワードが条件を満たしていません。次の条件を満たしてください。\n 8文字以上 \n 少なくとも 1 つの数字を含む \n 少なくとも 1 つの大文字を含む \n 少なくとも 1 つの小文字を含む"
                    )
                    return .none
                }
                state.isLoading = true
                return .task(Action.received) { [password = state.password1, appState = state.$appState] in
                    try await confirmSignInUseCase(password: password, appState: appState)
                }
                .cancellable(id: ConfirmSignInCancellationID.submit, cancelInFlight: true)
            case .dismissTapped:
                return .dismiss
            case .received(.success(.signedIn)):
                state.isLoading = false
                return .none
            case .received(.success(.notAllowed)):
                state.isLoading = false
                return .none
            case .received(.failure(let error)):
                state.isLoading = false
                state.alert = AlertFeature.error("送信に失敗しました。\(error.message)")
                return .none
            case .alert:
                state.alert = nil
                return .none
            }
        }
        .ifLet(\.$alert, action: \.alert)
    }
}
