import ComposableArchitecture
import Shared
import SwiftUI

private let sponsorshipSubscriptionURL = URL(string: "https://apps.apple.com/account/subscriptions")!

struct AdvertiserSponsorshipScreen: View {
    @SwiftUI.Bindable var store: StoreOf<AdvertiserSponsorshipFeature>

    var body: some View {
        AdvertiserSponsorshipContentView(
            festivals: store.festivals,
            selectedFestivalId: Binding(
                get: { store.selectedFestivalId ?? "" },
                set: { store.send(.festivalSelected($0)) }
            ),
            selectedPlan: Binding(
                get: { store.selectedPlan },
                set: { store.send(.planSelected($0)) }
            ),
            selectedMode: Binding(
                get: { store.selectedMode },
                set: { store.send(.modeSelected($0)) }
            ),
            name: Binding(
                get: { store.name },
                set: { store.send(.nameChanged($0)) }
            ),
            selectedYear: store.selectedEdition?.year,
            activeSponsorship: store.activeSponsorship,
            activeSponsorshipYear: store.editions.first { $0.id == store.activeSponsorship?.sponsorship.editionId }?
                .year,
            activePurchaseMode: store.purchaseModeForActiveSponsorship,
            activeStoreCount: store.hasLoadedStores
                ? store.activeSponsorship.map { store.storeCounts[$0.festivalId, default: 0] }
                : nil,
            isSponsorshipsLoading: store.isSponsorshipsLoading,
            sponsorshipsErrorMessage: store.sponsorshipsErrorMessage,
            hasConfirmedSponsorships: store.hasConfirmedSponsorships,
            product: store.currentProduct,
            isCatalogLoading: store.productCatalog.isLoading,
            catalogErrorMessage: store.productCatalog.errorMessage,
            isAvailabilityLoading: store.isAvailabilityLoading,
            availability: store.availability,
            availabilityErrorMessage: store.availabilityErrorMessage,
            isAnnualContractLoading: store.isAnnualContractLoading,
            annualContractErrorMessage: store.annualContractErrorMessage,
            annualContractMessage: store.annualContractMessage,
            canSelectAnnualMode: store.canSelectAnnualPurchaseMode,
            canPurchase: store.canPurchaseSelectedProduct,
            isPurchasing: store.isPurchasing,
            isRestoring: store.isRestoring,
            isRecovering: store.isRecovering,
            recoveryTransactionId: store.recoveryTransactionId,
            recoveryRequiresInput: store.recoveryRequiresInput,
            onRetrySponsorships: { store.send(.retrySponsorshipsTapped) },
            onRetryAvailability: { store.send(.retryAvailabilityTapped) },
            onRetryAnnualContracts: { store.send(.retryAnnualContractsTapped) },
            onRetryProducts: { store.send(.retryProductsTapped) },
            onPurchase: { store.send(.purchaseTapped) },
            onRestore: { store.send(.restoreTapped) },
            onRecover: { store.send(.recoverTapped) }
        )
        .alert($store.scope(state: \.alert, action: \.alert))
        .task { store.send(.onAppear) }
    }
}

struct AdvertiserSponsorshipContentView: View {
    let festivals: [Festival]
    @Binding var selectedFestivalId: Festival.ID
    @Binding var selectedPlan: SponsorshipPlan
    @Binding var selectedMode: SponsorshipPurchaseMode
    @Binding var name: String
    let selectedYear: Int?
    let activeSponsorship: AdvertiserSponsorship?
    let activeSponsorshipYear: Int?
    let activePurchaseMode: SponsorshipPurchaseMode?
    let activeStoreCount: Int?
    let isSponsorshipsLoading: Bool
    let sponsorshipsErrorMessage: String?
    let hasConfirmedSponsorships: Bool
    let product: SponsorshipProduct?
    let isCatalogLoading: Bool
    let catalogErrorMessage: String?
    let isAvailabilityLoading: Bool
    let availability: SponsorshipAvailabilityResponse?
    let availabilityErrorMessage: String?
    let isAnnualContractLoading: Bool
    let annualContractErrorMessage: String?
    let annualContractMessage: String?
    let canSelectAnnualMode: Bool
    let canPurchase: Bool
    let isPurchasing: Bool
    let isRestoring: Bool
    let isRecovering: Bool
    let recoveryTransactionId: String?
    let recoveryRequiresInput: Bool
    let onRetrySponsorships: () -> Void
    let onRetryAvailability: () -> Void
    let onRetryAnnualContracts: () -> Void
    let onRetryProducts: () -> Void
    let onPurchase: () -> Void
    let onRestore: () -> Void
    let onRecover: () -> Void

    private var isBusy: Bool { isPurchasing || isRestoring || isRecovering }

    var body: some View {
        Form {
            Section("祭典") {
                if festivals.isEmpty {
                    Text("祭典情報を取得できません")
                        .foregroundStyle(.secondary)
                } else {
                    Picker("祭典", selection: $selectedFestivalId) {
                        ForEach(festivals) { festival in
                            Text(festival.name).tag(festival.id)
                        }
                    }
                    .disabled(isBusy)
                }
                if let selectedYear {
                    LabeledContent("年度", value: "\(selectedYear)年度")
                }
            }

            if isSponsorshipsLoading {
                Section("協賛資格") { ProgressView("資格を確認中") }
            } else if let sponsorshipsErrorMessage {
                Section("協賛資格") {
                    Text("資格を確認できませんでした。\n\(sponsorshipsErrorMessage)")
                        .foregroundStyle(.secondary)
                    Button("再試行", systemImage: "arrow.clockwise", action: onRetrySponsorships)
                }
            } else if let activeSponsorship {
                existingSponsorshipSection(activeSponsorship)
            } else if hasConfirmedSponsorships {
                Section("協賛プラン") {
                    TextField("掲載名", text: $name)
                        .textInputAutocapitalization(.words)
                    Picker("プラン", selection: $selectedPlan) {
                        Text("Gold").tag(SponsorshipPlan.gold)
                        Text("Platinum").tag(SponsorshipPlan.platinum)
                    }
                    .pickerStyle(.segmented)
                    Text(selectedPlan == .gold ? "所有店舗の掲載資格と広告非表示が適用されます。" : "所有店舗の掲載と広告配信資格が適用されます。")
                        .foregroundStyle(.secondary)
                    Picker("購入方式", selection: $selectedMode) {
                        Text("当年度のみ").tag(SponsorshipPurchaseMode.single)
                        Text("年額自動更新").tag(SponsorshipPurchaseMode.annual).disabled(!canSelectAnnualMode)
                    }
                    .disabled(isBusy)

                    if isAnnualContractLoading {
                        ProgressView("年額契約を確認中")
                    } else if let annualContractErrorMessage {
                        Text("年額契約を確認できません。\(annualContractErrorMessage) 年額を選ぶには再試行してください。")
                            .foregroundStyle(.secondary)
                        Button("年額契約を再試行", systemImage: "arrow.clockwise", action: onRetryAnnualContracts)
                            .disabled(isBusy)
                    } else if let annualContractMessage {
                        Text(annualContractMessage)
                            .foregroundStyle(.secondary)
                    }

                    if isCatalogLoading && product == nil {
                        ProgressView("価格を取得中")
                    } else if let catalogErrorMessage, product == nil {
                        Text("購入価格を確認できません。\n\(catalogErrorMessage)")
                            .foregroundStyle(.secondary)
                        Button("再試行", systemImage: "arrow.clockwise", action: onRetryProducts)
                            .disabled(isCatalogLoading)
                            .loadingIndicator(isLoading: isCatalogLoading)
                    } else if let product {
                        LabeledContent("価格", value: product.displayPrice)
                        if selectedMode == .annual {
                            Text("1年ごとに自動更新されます。解約はAppleのサブスクリプション管理から行えます。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if isAvailabilityLoading {
                        ProgressView("対象年度と募集状況を確認中")
                    } else if let availabilityErrorMessage {
                        Text("対象年度と募集状況を確認できないため購入できません。\n\(availabilityErrorMessage)")
                            .foregroundStyle(.secondary)
                        Button("対象年度と募集状況を再試行", systemImage: "arrow.clockwise", action: onRetryAvailability)
                            .disabled(isBusy)
                    } else if let availability {
                        if selectedYear == nil {
                            Text("対象年度情報を確認できません。再取得してください。")
                                .foregroundStyle(.secondary)
                            Button("対象年度を再試行", systemImage: "arrow.clockwise", action: onRetryAvailability)
                                .disabled(isBusy)
                        }
                        if selectedPlan == .platinum {
                            LabeledContent("募集状況", value: "\(availability.platinumCount) / 20")
                            if availability.platinumCount >= 20 {
                                Text("Platinumの新規募集は停止しています。")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        Text("対象年度と募集状況を確認してから購入できます。")
                            .foregroundStyle(.secondary)
                        Button("確認を再試行", systemImage: "arrow.clockwise", action: onRetryAvailability)
                            .disabled(isBusy)
                    }

                    Button("購入する", systemImage: "checkmark.seal", action: onPurchase)
                        .disabled(!canPurchase)
                        .loadingIndicator(isLoading: isPurchasing)
                }
            }

            Section("購入情報") {
                Button("購入を復元", systemImage: "arrow.clockwise", action: onRestore)
                    .disabled(isBusy)
                    .loadingIndicator(isLoading: isRestoring)
                if recoveryTransactionId != nil {
                    Text(
                        recoveryRequiresInput
                            ? "未確定の購入があります。表示中の祭典・掲載名を確認して回復してください。"
                            : "未確定の購入があります。資格を確認して回復してください。"
                    )
                    .foregroundStyle(.secondary)
                    Button("未確定の購入を回復", action: onRecover)
                        .disabled(
                            isBusy || selectedFestivalId.isEmpty
                                || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                        .loadingIndicator(isLoading: isRecovering)
                }
            }
        }
        .navigationTitle("協賛")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func existingSponsorshipSection(_ item: AdvertiserSponsorship) -> some View {
        Section("購入済みの協賛") {
            LabeledContent("掲載名", value: item.sponsorship.name)
            LabeledContent("年度", value: activeSponsorshipYear.map { "\($0)年度" } ?? "確認中")
            LabeledContent("プラン", value: planName(item.sponsorship.plan))
            LabeledContent("購入方式", value: activePurchaseMode.map(purchaseModeName) ?? "購入履歴を確認できません")
            LabeledContent("対象店舗数", value: activeStoreCount.map { "\($0)店舗" } ?? "確認できません")
            Text("この祭典では再購入・アップグレードできません。")
                .foregroundStyle(.secondary)
            if activePurchaseMode == .annual {
                Link("サブスクリプションを管理", destination: sponsorshipSubscriptionURL)
            }
        }
    }

    private func planName(_ plan: SponsorshipPlan) -> String {
        switch plan {
        case .silver: "Silver"
        case .gold: "Gold"
        case .platinum: "Platinum"
        }
    }

    private func purchaseModeName(_ mode: SponsorshipPurchaseMode) -> String {
        switch mode {
        case .single: "当年度のみ"
        case .annual: "年額自動更新"
        }
    }
}

#Preview {
    NavigationStack {
        AdvertiserSponsorshipContentView(
            festivals: [
                Festival(id: "festival", name: "祭典", subname: "祭典", base: Coordinate(latitude: 35, longitude: 139))
            ],
            selectedFestivalId: .constant("festival"),
            selectedPlan: .constant(.platinum),
            selectedMode: .constant(.annual),
            name: .constant("地域商店"),
            selectedYear: 2026,
            activeSponsorship: nil,
            activeSponsorshipYear: nil,
            activePurchaseMode: nil,
            activeStoreCount: nil,
            isSponsorshipsLoading: false,
            sponsorshipsErrorMessage: nil,
            hasConfirmedSponsorships: true,
            product: SponsorshipProduct(
                id: .platinumAnnual, plan: .platinum, mode: .annual, displayName: "Platinum", displayPrice: "¥5,000"),
            isCatalogLoading: false,
            catalogErrorMessage: nil,
            isAvailabilityLoading: false,
            availability: SponsorshipAvailabilityResponse(editionId: "edition", platinumCount: 4),
            availabilityErrorMessage: nil,
            isAnnualContractLoading: false,
            annualContractErrorMessage: nil,
            annualContractMessage: nil,
            canSelectAnnualMode: true,
            canPurchase: true,
            isPurchasing: false,
            isRestoring: false,
            isRecovering: false,
            recoveryTransactionId: nil,
            recoveryRequiresInput: false,
            onRetrySponsorships: {}, onRetryAvailability: {}, onRetryAnnualContracts: {}, onRetryProducts: {},
            onPurchase: {}, onRestore: {}, onRecover: {}
        )
    }
}
