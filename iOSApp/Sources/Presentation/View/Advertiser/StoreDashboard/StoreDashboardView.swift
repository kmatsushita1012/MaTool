import ComposableArchitecture
import SwiftUI

struct StoreDashboardScreen: View {
    @SwiftUI.Bindable var store: StoreOf<StoreDashboardFeature>

    var body: some View {
        StoreDashboardContentView(
            storeName: store.store.name,
            qualificationStatus: store.qualificationStatus,
            publicationStatus: store.publicationStatus,
            bannerDeliveryStatus: store.bannerDeliveryStatus,
            interstitialDeliveryStatus: store.interstitialDeliveryStatus,
            isOwnerPaused: Binding(
                get: { store.store.ownerPaused },
                set: { store.send(.ownerPausedChanged($0)) }
            ),
            isPauseUpdating: store.isPauseUpdating,
            onBannerTapped: { store.send(.bannerTapped) },
            onInterstitialTapped: { store.send(.interstitialTapped) },
            onEditTapped: { store.send(.editTapped) }
        )
        .modifier(StoreDashboardDestinations(store: store))
        .alert($store.scope(state: \.alert, action: \.alert))
    }
}

private struct StoreDashboardDestinations: ViewModifier {
    @SwiftUI.Bindable var store: StoreOf<StoreDashboardFeature>

    func body(content: Content) -> some View {
        content
            .fullScreenCover(
                item: $store.scope(
                    state: \.destination?.storeEdit,
                    action: \.destination.storeEdit
                )
            ) { editStore in
                NavigationStack {
                    StoreEditScreen(store: editStore)
                }
            }
            .fullScreenCover(
                item: $store.scope(
                    state: \.destination?.storeAdImage,
                    action: \.destination.storeAdImage
                )
            ) { imageStore in
                NavigationStack {
                    ImageEditScreen(store: imageStore)
                }
            }
    }
}

struct StoreDashboardContentView: View {
    let storeName: String
    let qualificationStatus: String
    let publicationStatus: String
    let bannerDeliveryStatus: String
    let interstitialDeliveryStatus: String
    @Binding var isOwnerPaused: Bool
    let isPauseUpdating: Bool
    let onBannerTapped: () -> Void
    let onInterstitialTapped: () -> Void
    let onEditTapped: () -> Void

    var body: some View {
        Form {
            Section("協賛資格") {
                LabeledContent("適用プラン", value: qualificationStatus)
            }

            Section("公開・配信状況") {
                LabeledContent("店舗公開", value: publicationStatus)
                LabeledContent("バナー広告", value: bannerDeliveryStatus)
                LabeledContent("全画面広告", value: interstitialDeliveryStatus)
            }

            Section("広告") {
                NavigationItemView(title: "バナー広告", status: bannerDeliveryStatus, onTap: onBannerTapped)
                    .disabled(isPauseUpdating)
                NavigationItemView(title: "全画面広告", status: interstitialDeliveryStatus, onTap: onInterstitialTapped)
                    .disabled(isPauseUpdating)
                Toggle("広告配信を一時停止", isOn: $isOwnerPaused)
                    .disabled(isPauseUpdating)
            }

            Section("店舗情報") {
                NavigationItemView(title: "基本情報を編集", onTap: onEditTapped)
                    .disabled(isPauseUpdating)
            }
        }
        .navigationTitle(storeName)
        .navigationBarTitleDisplayMode(.large)
    }
}

#Preview {
    NavigationStack {
        StoreDashboardContentView(
            storeName: "テスト店舗",
            qualificationStatus: "Platinum・2026年度",
            publicationStatus: "公開可能",
            bannerDeliveryStatus: "配信可能",
            interstitialDeliveryStatus: "画像未設定",
            isOwnerPaused: .constant(false),
            isPauseUpdating: false,
            onBannerTapped: {},
            onInterstitialTapped: {},
            onEditTapped: {}
        )
    }
}
