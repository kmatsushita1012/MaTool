import ComposableArchitecture
import Foundation
import Shared
import SwiftUI

struct SilverSponsorshipScreen: View {
    @SwiftUI.Bindable var store: StoreOf<SilverSponsorshipFeature>

    var body: some View {
        SilverSponsorshipContentView(
            festivalName: store.festivalName,
            editionYear: store.editionYear,
            confirmedPlan: store.confirmedPlan,
            isEntitlementConfirmed: store.isEntitlementConfirmed,
            canRetryEntitlement: store.canRetryEntitlement,
            productCatalog: store.productCatalog,
            name: $store.name,
            purchaseMode: $store.purchaseMode,
            statusMessage: store.statusMessage,
            isPurchasing: store.isPurchasing,
            isRestoring: store.isRestoring,
            recoveringTransactionId: store.recoveringTransactionId,
            pendingRecoveries: store.pendingRecoveries,
            canPurchase: store.canPurchase,
            onEntitlementRetry: { store.send(.entitlementRetryTapped) },
            onProductsRetry: { store.send(.retryProductsTapped) },
            onPurchase: { store.send(.purchaseTapped) },
            onRestore: { store.send(.restoreTapped) },
            canRecover: { store.state.canRecover(transactionId: $0) },
            onRecover: { store.send(.recoverTapped($0)) }
        )
        .task { store.send(.appeared) }
    }
}

struct SilverSponsorshipContentView: View {
    let festivalName: String?
    let editionYear: Int?
    let confirmedPlan: SponsorshipPlan?
    let isEntitlementConfirmed: Bool
    let canRetryEntitlement: Bool
    let productCatalog: SponsorshipProductCatalog
    @Binding var name: String
    @Binding var purchaseMode: SponsorshipPurchaseMode
    let statusMessage: String?
    let isPurchasing: Bool
    let isRestoring: Bool
    let recoveringTransactionId: String?
    let pendingRecoveries: [PendingSilverSponsorshipRecovery]
    let canPurchase: Bool
    let onEntitlementRetry: () -> Void
    let onProductsRetry: () -> Void
    let onPurchase: () -> Void
    let onRestore: () -> Void
    let canRecover: (String) -> Bool
    let onRecover: (String) -> Void

    private var selectedProduct: SponsorshipProduct? {
        productCatalog.product(plan: .silver, mode: purchaseMode)
    }

    var body: some View {
        Form {
            Section("祭典") {
                LabeledContent("祭典", value: festivalName ?? "未設定")
                LabeledContent("年度", value: editionYear.map { "\($0)年度" } ?? "未設定")
            }

            Section("Silver特典") {
                Label("協賛者一覧に掲載", systemImage: "person.3")
                Label("協賛した祭典の当年度は広告を非表示", systemImage: "nosign")
                Text("会員登録や店舗登録をせずに応援できます。")
                    .foregroundStyle(.secondary)
            }

            if let confirmedPlan {
                Section("協賛資格") {
                    LabeledContent("状態", value: "\(confirmedPlan.displayName)協賛済み")
                    if let editionYear {
                        Text("\(editionYear)年度の資格です。")
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                purchaseSection
            }

            Section("購入の復元") {
                Button("購入を復元", systemImage: "arrow.clockwise", action: onRestore)
                    .disabled(isPurchasing || isRestoring || recoveringTransactionId != nil)
                    .loadingIndicator(isLoading: isRestoring)
                if let statusMessage {
                    Text(statusMessage)
                        .foregroundStyle(.secondary)
                }
                if !pendingRecoveries.isEmpty {
                    Text("未登録の購入です。祭典と掲載名を確認してから、この祭典に紐付けてください。")
                        .foregroundStyle(.secondary)
                    ForEach(pendingRecoveries) { recovery in
                        Button(
                            "\(recovery.productId.purchaseMode.displayName)を現在の祭典に復元",
                            systemImage: "arrow.uturn.forward"
                        ) {
                            onRecover(recovery.transactionId)
                        }
                        .disabled(!canRecover(recovery.transactionId))
                        .loadingIndicator(isLoading: recoveringTransactionId == recovery.transactionId)
                    }
                }
            }
        }
        .navigationTitle("祭典を応援")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var purchaseSection: some View {
        Section("購入") {
            TextField("掲載名", text: $name)
                .textInputAutocapitalization(.never)

            Picker("購入方式", selection: $purchaseMode) {
                Text("当年度のみ").tag(SponsorshipPurchaseMode.single)
                Text("年額自動更新").tag(SponsorshipPurchaseMode.annual)
            }

            if productCatalog.isLoading {
                ProgressView("商品を確認しています")
            } else if let errorMessage = productCatalog.errorMessage {
                ContentUnavailableView {
                    Label("購入商品を取得できません", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("再試行", action: onProductsRetry)
                }
            } else if let selectedProduct {
                LabeledContent("価格", value: selectedProduct.displayPrice)
                if purchaseMode == .annual {
                    Text("年額はAppleを通じて1年ごとに自動更新されます。更新・解約はApple Accountのサブスクリプション設定で管理できます。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let subscriptionsURL = URL(string: "https://apps.apple.com/account/subscriptions") {
                        Link("サブスクリプションを管理", destination: subscriptionsURL)
                    }
                } else {
                    Text("当年度のみの購入です。翌年度への自動更新はありません。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if !isEntitlementConfirmed {
                Label("協賛資格が未確認です。確認後に購入できます。", systemImage: "hourglass")
                    .foregroundStyle(.secondary)
                if canRetryEntitlement {
                    Button("資格を再確認", systemImage: "arrow.clockwise", action: onEntitlementRetry)
                }
            }

            if editionYear == nil {
                Label("対象年度が設定されていないため購入できません。", systemImage: "calendar.badge.exclamationmark")
                    .foregroundStyle(.secondary)
            }

            Button("Silverで応援する", systemImage: "heart", action: onPurchase)
                .disabled(!canPurchase)
                .loadingIndicator(isLoading: isPurchasing)
        }
    }
}

private extension SponsorshipPlan {
    var displayName: String {
        switch self {
        case .silver: "Silver"
        case .gold: "Gold"
        case .platinum: "Platinum"
        }
    }
}

private extension SponsorshipPurchaseMode {
    var displayName: String {
        switch self {
        case .single: "当年度のみの購入"
        case .annual: "年額自動更新"
        }
    }
}

#Preview {
    SilverSponsorshipContentView(
        festivalName: "テスト祭典",
        editionYear: 2026,
        confirmedPlan: nil,
        isEntitlementConfirmed: true,
        canRetryEntitlement: false,
        productCatalog: SponsorshipProductCatalog(
            products: [
                SponsorshipProduct(
                    id: .silverSingle,
                    plan: .silver,
                    mode: .single,
                    displayName: "Silver 当年度",
                    displayPrice: "¥500"
                ),
                SponsorshipProduct(
                    id: .silverAnnual,
                    plan: .silver,
                    mode: .annual,
                    displayName: "Silver 年額",
                    displayPrice: "¥500/年"
                )
            ],
            hasAttemptedLoad: true
        ),
        name: .constant(""),
        purchaseMode: .constant(.single),
        statusMessage: nil,
        isPurchasing: false,
        isRestoring: false,
        recoveringTransactionId: nil,
        pendingRecoveries: [],
        canPurchase: false,
        onEntitlementRetry: {},
        onProductsRetry: {},
        onPurchase: {},
        onRestore: {},
        canRecover: { _ in false },
        onRecover: { _ in }
    )
}
