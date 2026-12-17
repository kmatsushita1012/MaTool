//
//  LoginView.swift
//  MaTool
//
//  Created by 松下和也 on 2025/03/20.
//

import SwiftUI
import ComposableArchitecture
import UIKit

struct LoginScreen: View {
    @SwiftUI.Bindable var store: StoreOf<LoginFeature>
    @Dependency(\.values.contactURL) private var contactURLString
    #if DEBUG
        @Dependency(\.debugLoginCredentials) private var debugLoginCredentials
    #endif

    var body: some View {
        var contentView = LoginContentView(
            id: $store.id,
            password: $store.password,
            contactURL: URL(string: contactURLString),
            errorMessage: store.errorMessage,
            isLoading: store.isLoading,
            onResetPasswordTapped: { store.send(.resetPasswordTapped) },
            onSignInTapped: { store.send(.signInTapped) },
            onCreateAccountTapped: nil
        )
        #if DEBUG
            contentView.debugLoginRoles = debugLoginCredentials.availableRoles
            contentView.onDebugLoginSelected = { store.send(.debugLoginSelected($0)) }
        #endif
        return
            contentView
            .fullScreenCover(
                item: $store.scope(state: \.destination?.confirmSignIn, action: \.destination.confirmSignIn)
            ) { store in
                NavigationStack {
                    ConfirmSignInView(store: store)
                }
            }
            .fullScreenCover(
                item: $store.scope(state: \.destination?.resetPassword, action: \.destination.resetPassword)
            ) { store in
                NavigationStack {
                    ResetPasswordView(store: store)
                }
            }
    }
}

typealias LoginView = LoginScreen

struct LoginContentView: View {
    @Binding var id: String
    @Binding var password: String
    let contactURL: URL?
    let errorMessage: String?
    let isLoading: Bool
    #if DEBUG
        var debugLoginRoles: [DebugLoginCredentials.Role] = []
        var onDebugLoginSelected: (DebugLoginCredentials.Role) -> Void = { _ in }
    #endif
    var identifierKind: LoginIdentifierKind = .username
    let onResetPasswordTapped: () -> Void
    let onSignInTapped: () -> Void
    var createAccountTitle: LocalizedStringResource? = nil
    var onCreateAccountTapped: (() -> Void)? = nil

    @FocusState private var focusedField: Field?

    private enum Field {
        case identifier
        case password
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("ログイン")
                .font(.largeTitle)
            TextField(identifierKind.title, text: $id)
                .textContentType(identifierKind.contentType)
                .keyboardType(identifierKind.keyboardType)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .modifier(AuthTextFieldModifier())
                .focused($focusedField, equals: .identifier)

            PasswordTextField(
                "パスワード",
                text: $password,
                focusedField: $focusedField,
                equals: .password
            )

            Button("ログイン") {
                onSignInTapped()
                focusedField = nil
            }
            .buttonStyle(PrimaryButtonStyle())
            .loadingIndicator(isLoading: isLoading)

            #if DEBUG
                if !debugLoginRoles.isEmpty {
                    Menu {
                        ForEach(debugLoginRoles) { role in
                            Button(role.title) {
                                onDebugLoginSelected(role)
                                focusedField = nil
                            }
                        }
                    } label: {
                        Label("デバッグログイン", systemImage: "ladybug")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(isLoading)
                }
            #endif

            Button("パスワードを忘れた場合") {
                onResetPasswordTapped()
                focusedField = nil
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .disabled(isLoading)

            if let createAccountTitle, let onCreateAccountTapped {
                Button(createAccountTitle) {
                    onCreateAccountTapped()
                    focusedField = nil
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(isLoading)
            }

            if let contactURL {
                Link(
                    "ログインできない場合: お問い合わせフォーム",
                    destination: contactURL
                )
            }

            Text(errorMessage ?? " ")
                .foregroundStyle(.red)
                .opacity(errorMessage == nil ? 0 : 1)
        }
        .padding()
    }
}

enum LoginIdentifierKind {
    case username
    case email

    var title: LocalizedStringKey {
        switch self {
        case .username: "ID"
        case .email: "メールアドレス"
        }
    }

    var contentType: UITextContentType {
        switch self {
        case .username: .username
        case .email: .emailAddress
        }
    }

    var keyboardType: UIKeyboardType {
        switch self {
        case .username: .default
        case .email: .default
        }
    }
}

#if DEBUG
    private extension DebugLoginCredentials.Role {
        var title: String {
            switch self {
            case .headquarter: "本部管理者"
            case .district: "町管理者"
            case .advertiser: "広告主"
            }
        }
    }
#endif

#Preview {
    LoginContentView(
        id: .constant(""),
        password: .constant(""),
        contactURL: nil,
        errorMessage: nil,
        isLoading: false,
        onResetPasswordTapped: {},
        onSignInTapped: {},
        onCreateAccountTapped: nil
    )
}
