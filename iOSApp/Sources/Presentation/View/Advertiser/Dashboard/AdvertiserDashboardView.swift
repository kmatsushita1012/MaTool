import ComposableArchitecture
import Shared
import SwiftUI

struct AdvertiserDashboardScreen: View {
    @SwiftUI.Bindable var store: StoreOf<AdvertiserDashboardFeature>

    var body: some View {
        AdvertiserDashboardContentView(
            stores: store.stores,
            festivals: store.festivals,
            sponsorships: store.sponsorships,
            editions: store.editions,
            storeCounts: Dictionary(grouping: store.stores, by: \.festivalId).mapValues(\.count),
            isLoading: store.isLoading,
            isSponsorshipsLoading: store.isSponsorshipsLoading,
            isPurchaseHistoryLoading: store.isPurchaseHistoryLoading,
            sponsorshipsLoadErrorMessage: store.sponsorshipsLoadErrorMessage,
            purchaseHistoryLoadErrorMessage: store.purchaseHistoryLoadErrorMessage,
            isSigningOut: store.isSigningOut,
            isSettingsLoading: store.isSettingsLoading,
            onStoreTapped: { store.send(.storeTapped($0)) },
            onSponsorshipTapped: { store.send(.sponsorshipTapped($0)) },
            onAddSponsorshipTapped: { store.send(.addSponsorshipTapped) },
            onPurchaseHistoryTapped: { store.send(.purchaseHistoryTapped) },
            onRetrySponsorshipsTapped: { store.send(.retrySponsorshipsTapped) },
            onRetryHistoryTapped: { store.send(.retryPurchaseHistoryTapped) },
            onAddStoreTapped: { store.send(.addStoreTapped) },
            onChangePasswordTapped: { store.send(.changePasswordTapped) },
            onUpdateEmailTapped: { store.send(.updateEmailTapped) },
            onSettingsTapped: { store.send(.settingsTapped) },
            onSignOutTapped: { store.send(.signOutTapped) }
        )
        .modifier(AdvertiserDashboardDestinations(store: store))
        .modifier(
            DashboardAccountDestinations(
                changePassword: $store.scope(
                    state: \.destination?.changePassword, action: \.destination.changePassword),
                updateEmail: $store.scope(state: \.destination?.updateEmail, action: \.destination.updateEmail),
                settings: $store.scope(state: \.destination?.settings, action: \.destination.settings)
            )
        )
        .alert($store.scope(state: \.alert, action: \.alert))
        .task { store.send(.onAppear) }
    }
}

private struct AdvertiserDashboardDestinations: ViewModifier {
    @SwiftUI.Bindable var store: StoreOf<AdvertiserDashboardFeature>

    func body(content: Content) -> some View {
        content
            .fullScreenCover(
                item: $store.scope(
                    state: \.destination?.storeCreate,
                    action: \.destination.storeCreate
                )
            ) { createStore in
                NavigationStack {
                    StoreEditScreen(store: createStore)
                }
            }
            .navigationDestination(
                item: $store.scope(
                    state: \.destination?.storeDashboard,
                    action: \.destination.storeDashboard
                )
            ) { store in
                StoreDashboardScreen(store: store)
            }
            .navigationDestination(
                item: $store.scope(
                    state: \.destination?.sponsorship,
                    action: \.destination.sponsorship
                )
            ) { sponsorshipStore in
                AdvertiserSponsorshipScreen(store: sponsorshipStore)
            }
            .navigationDestination(
                item: $store.scope(
                    state: \.destination?.purchaseHistory,
                    action: \.destination.purchaseHistory
                )
            ) { historyStore in
                SponsorshipPurchaseHistoryScreen(store: historyStore)
            }
    }
}

struct AdvertiserDashboardContentView: View {
    let stores: [AdvertiserStore]
    let festivals: [Festival]
    let sponsorships: [AdvertiserSponsorship]
    let editions: [Edition]
    let storeCounts: [Festival.ID: Int]
    let isLoading: Bool
    let isSponsorshipsLoading: Bool
    let isPurchaseHistoryLoading: Bool
    let sponsorshipsLoadErrorMessage: String?
    let purchaseHistoryLoadErrorMessage: String?
    let isSigningOut: Bool
    let isSettingsLoading: Bool
    let onStoreTapped: (AdvertiserStore) -> Void
    let onSponsorshipTapped: (AdvertiserSponsorship) -> Void
    let onAddSponsorshipTapped: () -> Void
    let onPurchaseHistoryTapped: () -> Void
    let onRetrySponsorshipsTapped: () -> Void
    let onRetryHistoryTapped: () -> Void
    let onAddStoreTapped: () -> Void
    let onChangePasswordTapped: () -> Void
    let onUpdateEmailTapped: () -> Void
    let onSettingsTapped: () -> Void
    let onSignOutTapped: () -> Void

    private var isNavigationDisabled: Bool {
        isLoading || isSigningOut || isSettingsLoading
    }

    var body: some View {
        List {
            Section("協賛") {
                if isSponsorshipsLoading && sponsorships.isEmpty {
                    ProgressView("協賛資格を読み込み中")
                } else if let sponsorshipsLoadErrorMessage {
                    Text("協賛資格を確認できませんでした。\n\(sponsorshipsLoadErrorMessage)")
                        .foregroundStyle(.secondary)
                    Button("再試行", systemImage: "arrow.clockwise", action: onRetrySponsorshipsTapped)
                        .disabled(isSponsorshipsLoading)
                } else if sponsorships.isEmpty {
                    Text("協賛資格はありません")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(sponsorships, id: \.sponsorship.id) { sponsorship in
                        NavigationItemView(
                            title: sponsorshipTitle(sponsorship),
                            status: sponsorshipStatus(sponsorship),
                            onTap: { onSponsorshipTapped(sponsorship) }
                        )
                    }
                }

                Button("協賛する祭典を追加", systemImage: "plus", action: onAddSponsorshipTapped)
                    .disabled(isNavigationDisabled || festivals.isEmpty)
                Button("購入履歴", systemImage: "clock.arrow.circlepath", action: onPurchaseHistoryTapped)
                    .disabled(isNavigationDisabled)
                if isPurchaseHistoryLoading {
                    ProgressView("購入履歴を読み込み中")
                } else if let purchaseHistoryLoadErrorMessage {
                    LabeledContent("購入履歴を取得できません", value: purchaseHistoryLoadErrorMessage)
                    Button("購入履歴を再試行", action: onRetryHistoryTapped)
                }
            }

            Section("所有店舗") {
                if isLoading && stores.isEmpty {
                    ProgressView()
                } else if stores.isEmpty {
                    Text("店舗がありません")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(stores) { store in
                        NavigationItemView(
                            title: store.name,
                            status: statusText(for: store),
                            onTap: { onStoreTapped(store) }
                        )
                        .disabled(isNavigationDisabled)
                    }
                }

                Button("店舗を追加", systemImage: "plus", action: onAddStoreTapped)
                    .disabled(isNavigationDisabled)
            }

            Section("アカウント") {
                Button("パスワード変更", action: onChangePasswordTapped)
                    .disabled(isNavigationDisabled)
                Button("メールアドレス変更", action: onUpdateEmailTapped)
                    .disabled(isNavigationDisabled)
                Button("ログアウト", action: onSignOutTapped)
                    .foregroundStyle(.red)
                    .loadingIndicator(isLoading: isSigningOut)
            }
        }
        .navigationTitle("広告主管理")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("設定", systemImage: "gearshape", action: onSettingsTapped)
                    .disabled(isNavigationDisabled)
            }
        }
    }

    private func sponsorshipTitle(_ item: AdvertiserSponsorship) -> String {
        let festivalName = festivals.first { $0.id == item.festivalId }?.name ?? item.festivalId
        let year = editions.first { $0.id == item.sponsorship.editionId }?.year
        return year.map { "\(festivalName)・\($0)年度" } ?? "\(festivalName)・年度確認中"
    }

    private func sponsorshipStatus(_ item: AdvertiserSponsorship) -> String {
        "\(planName(item.sponsorship.plan))・\(storeCounts[item.festivalId, default: 0])店舗"
    }

    private func planName(_ plan: SponsorshipPlan) -> String {
        switch plan {
        case .silver: "Silver"
        case .gold: "Gold"
        case .platinum: "Platinum"
        }
    }

    private func statusText(for store: AdvertiserStore) -> String {
        if store.moderationStatus == .suspended { return "掲載停止中" }
        return store.ownerPaused ? "掲載停止中" : "公開中"
    }
}

#Preview {
    NavigationStack {
        AdvertiserDashboardContentView(
            stores: [], festivals: [], sponsorships: [], editions: [], storeCounts: [:],
            isLoading: false, isSponsorshipsLoading: false, isPurchaseHistoryLoading: false,
            sponsorshipsLoadErrorMessage: nil, purchaseHistoryLoadErrorMessage: nil,
            isSigningOut: false, isSettingsLoading: false,
            onStoreTapped: { _ in }, onSponsorshipTapped: { _ in }, onAddSponsorshipTapped: {},
            onPurchaseHistoryTapped: {}, onRetrySponsorshipsTapped: {}, onRetryHistoryTapped: {},
            onAddStoreTapped: {}, onChangePasswordTapped: {}, onUpdateEmailTapped: {},
            onSettingsTapped: {}, onSignOutTapped: {}
        )
    }
}
