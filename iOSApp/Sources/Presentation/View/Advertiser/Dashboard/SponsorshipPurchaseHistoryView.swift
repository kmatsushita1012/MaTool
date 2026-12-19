import ComposableArchitecture
import Shared
import SwiftUI

struct SponsorshipPurchaseHistoryScreen: View {
    let store: StoreOf<SponsorshipPurchaseHistoryFeature>

    var body: some View {
        SponsorshipPurchaseHistoryContentView(
            festivals: store.festivals,
            editions: store.editions,
            history: store.history,
            isLoading: store.isLoading,
            errorMessage: store.errorMessage,
            onRetry: { store.send(.retryTapped) }
        )
        .task { store.send(.onAppear) }
    }
}

struct SponsorshipPurchaseHistoryContentView: View {
    let festivals: [Festival]
    let editions: [Edition]
    let history: [PurchaseHistoryItem]
    let isLoading: Bool
    let errorMessage: String?
    let onRetry: () -> Void

    var body: some View {
        List {
            if isLoading && history.isEmpty {
                ProgressView("購入履歴を読み込み中")
            } else if let errorMessage, history.isEmpty {
                ContentUnavailableView {
                    Label("購入履歴を読み込めません", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("再試行", action: onRetry)
                }
            } else if history.isEmpty {
                ContentUnavailableView("購入履歴はありません", systemImage: "clock.arrow.circlepath")
            }

            ForEach(history) { item in
                VStack(alignment: .leading, spacing: 8) {
                    Text(festivalEditionName(for: item))
                        .font(.headline)
                    LabeledContent("プラン", value: planName(for: item))
                    LabeledContent("購入方式", value: purchaseModeName(for: item))
                    Text(item.purchasedAt.formatted(date: .long, time: .shortened))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }
        }
        .navigationTitle("購入履歴")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func festivalEditionName(for item: PurchaseHistoryItem) -> String {
        let festivalName = festivals.first { $0.id == item.festivalId }?.name ?? "祭典情報を確認できません"
        guard let editionId = item.editionId,
            let year = editions.first(where: { $0.id == editionId })?.year
        else { return festivalName }
        return "\(festivalName)・\(year)年度"
    }

    private func planName(for item: PurchaseHistoryItem) -> String {
        let plan = item.plan ?? SponsorshipProductID(rawValue: item.productId)?.plan
        return switch plan {
        case .silver: "Silver"
        case .gold: "Gold"
        case .platinum: "Platinum"
        case nil: item.productId
        }
    }

    private func purchaseModeName(for item: PurchaseHistoryItem) -> String {
        return switch SponsorshipProductID(rawValue: item.productId)?.purchaseMode {
        case .single: "当年度購入"
        case .annual: "年額サブスクリプション"
        case nil: "購入方式を確認できません"
        }
    }
}

#Preview {
    NavigationStack {
        SponsorshipPurchaseHistoryContentView(
            festivals: [
                Festival(id: "festival", name: "祭典", subname: "祭典", base: Coordinate(latitude: 35, longitude: 139))
            ],
            editions: [Edition(id: "edition", festivalId: "festival", year: 2026)],
            history: [
                PurchaseHistoryItem(
                    transactionId: "transaction",
                    productId: SponsorshipProductID.platinumAnnual.rawValue,
                    purchasedAt: .now,
                    plan: .platinum,
                    festivalId: "festival",
                    editionId: "edition"
                )
            ],
            isLoading: false,
            errorMessage: nil,
            onRetry: {}
        )
    }
}
