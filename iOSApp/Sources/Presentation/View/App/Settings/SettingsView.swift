//
//  SettingsView.swift
//  MaTool
//
//  Created by 松下和也 on 2025/04/21.
//

import ComposableArchitecture
import SwiftUI
import Shared

struct SettingsScreen: View {
    @SwiftUI.Bindable var store: StoreOf<SettingsFeature>

    var body: some View {
        silverDestinations
            .navigationDestination(isPresented: licenseBinding) {
                LicenseView()
            }
            .alert($store.scope(state: \.alert, action: \.alert))
            #if DEBUG
                .sheet(item: $store.scope(state: \.debugMenu, action: \.debugMenu)) { debugMenuStore in
                    NavigationStack {
                        DebugMenuView(store: debugMenuStore)
                    }
                }
            #endif
    }

    private var base: some View {
        SettingsContentView(
            festivals: store.festivals,
            districts: store.districts,
            selectedFestival: $store.selectedFestival,
            selectedDistrict: $store.selectedDistrict,
            userGuide: store.userGuide,
            contact: store.contact,
            appVersion: store.appVersion,
            userRole: store.userRole,
            isParticipationLoading: store.isParticipationLoading,
            isSignOutLoading: store.isSignOutLoading,
            onLoginTapped: { store.send(.loginTapped) },
            onAdvertiserLoginTapped: { store.send(.advertiserLoginTapped) },
            onSignOutTapped: { store.send(.signOutTapped) },
            onLicenseTapped: { store.send(.licenseTapped) },
            onSilverSponsorshipTapped: { store.send(.silverSponsorshipTapped) },
            onSponsorshipCreditsTapped: { store.send(.sponsorshipCreditsTapped) },
            onDebugMenuTapped: {
                #if DEBUG
                    store.send(.debugMenuTapped)
                #endif
            }
        )
    }

    private var authDestinations: some View {
        base
            .navigationDestination(
                item: $store.scope(
                    state: \.destination?.login,
                    action: \.destination.login
                )
            ) { store in
                LoginView(store: store)
            }
            .navigationDestination(
                item: $store.scope(
                    state: \.destination?.advertiserAuth,
                    action: \.destination.advertiserAuth
                )
            ) { store in
                AdvertiserAuthScreen(store: store)
            }
    }

    private var creditDestinations: some View {
        authDestinations
            .navigationDestination(
                item: $store.scope(
                    state: \.destination?.sponsorshipCredits,
                    action: \.destination.sponsorshipCredits
                )
            ) { store in
                SponsorshipCreditsScreen(store: store)
            }
    }

    private var silverDestinations: some View {
        creditDestinations
            .navigationDestination(
                item: $store.scope(
                    state: \.destination?.silverSponsorship,
                    action: \.destination.silverSponsorship
                )
            ) { store in
                SilverSponsorshipScreen(store: store)
            }
    }

    private var licenseBinding: Binding<Bool> {
        Binding(
            get: { store.navigationDestination == .license },
            set: { isPresented in
                if !isPresented {
                    store.send(.licenseDismissed)
                }
            }
        )
    }
}

typealias SettingsView = SettingsScreen

struct SettingsContentView: View {
    let festivals: [Festival]
    let districts: [District]
    @Binding var selectedFestival: Festival?
    @Binding var selectedDistrict: District?
    let userGuide: URL?
    let contact: URL?
    let appVersion: String
    let userRole: UserRole
    let isParticipationLoading: Bool
    let isSignOutLoading: Bool
    let onLoginTapped: () -> Void
    let onAdvertiserLoginTapped: () -> Void
    let onSignOutTapped: () -> Void
    let onLicenseTapped: () -> Void
    let onSilverSponsorshipTapped: () -> Void
    let onSponsorshipCreditsTapped: () -> Void
    let onDebugMenuTapped: () -> Void

    var body: some View {
        Form {
            Section("参加設定") {
                Picker("祭典", selection: $selectedFestival) {
                    if festivals.isEmpty {
                        Text("未設定").tag(Optional<Festival>.none)
                    }
                    ForEach(festivals) { festival in
                        Text(festival.name).tag(Optional(festival))
                    }
                }
                .pickerStyle(.menu)
                .disabled(festivals.isEmpty || isParticipationLoading || isSignOutLoading)
                .overlay(alignment: .trailing) {
                    if isParticipationLoading {
                        ProgressView()
                            .controlSize(.small)
                    }
                }

                Picker("町", selection: $selectedDistrict) {
                    Text("未設定").tag(Optional<District>.none)
                    ForEach(districts) { district in
                        Text(district.name).tag(Optional(district))
                    }
                }
                .pickerStyle(.menu)
                .disabled(selectedFestival == nil || isParticipationLoading || isSignOutLoading)
                .overlay(alignment: .trailing) {
                    if isParticipationLoading {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }

            Section("アカウント") {
                if userRole == .guest {
                    Button("管理者ログイン", systemImage: "person.badge.key", action: onLoginTapped)
                        .disabled(isParticipationLoading || isSignOutLoading)
                    Button("広告主ログイン", systemImage: "storefront", action: onAdvertiserLoginTapped)
                        .disabled(isParticipationLoading || isSignOutLoading)
                } else {
                    Button("ログアウト", role: .destructive, action: onSignOutTapped)
                        .loadingIndicator(isLoading: isSignOutLoading)
                }
            }

            Section("協賛") {
                if userRole == .guest {
                    Button("祭典を応援", systemImage: "heart", action: onSilverSponsorshipTapped)
                }
                Button("協賛者一覧", systemImage: "person.3", action: onSponsorshipCreditsTapped)
            }

            Section("サポート") {
                if let userGuide {
                    Link("MaToolの使い方", destination: userGuide)
                }
                if let contact {
                    Link("お問い合わせ", destination: contact)
                }
                Button("ライセンス", action: onLicenseTapped)
                LabeledContent("バージョン", value: appVersion)
            }
        }
        .navigationTitle("設定")
        #if DEBUG
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Debug", systemImage: "ladybug", action: onDebugMenuTapped)
                }
            }
        #endif
    }
}

#Preview {
    SettingsContentView(
        festivals: [],
        districts: [],
        selectedFestival: .constant(nil),
        selectedDistrict: .constant(nil),
        userGuide: nil,
        contact: nil,
        appVersion: "",
        userRole: .guest,
        isParticipationLoading: false,
        isSignOutLoading: false,
        onLoginTapped: {},
        onAdvertiserLoginTapped: {},
        onSignOutTapped: {},
        onLicenseTapped: {},
        onSilverSponsorshipTapped: {},
        onSponsorshipCreditsTapped: {},
        onDebugMenuTapped: {}
    )
}
