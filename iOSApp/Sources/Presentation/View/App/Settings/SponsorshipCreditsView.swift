import ComposableArchitecture
import Shared
import SwiftUI

struct SponsorshipCreditsScreen: View {
    let store: StoreOf<SponsorshipCreditsFeature>

    var body: some View {
        SponsorshipCreditsContentView(
            festivalName: store.festivalName ?? "",
            editionYear: store.editionYear,
            credits: store.credits,
            status: store.status,
            onRetry: { store.send(.retryTapped) }
        )
        .task { store.send(.appeared) }
    }
}

struct SponsorshipCreditsContentView: View {
    let festivalName: String
    let editionYear: Int?
    let credits: [PublicSponsorshipCredit]
    let status: SponsorshipCreditsStatus
    let onRetry: () -> Void

    var body: some View {
        Group {
            if credits.isEmpty {
                emptyContent
            } else {
                creditsList
            }
        }
        .navigationTitle("協賛者一覧")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var emptyContent: some View {
        VStack(spacing: 0) {
            festivalEditionHeader
            Spacer(minLength: 20)
            Group {
                switch status {
                case .idle, .loading:
                    ProgressView("読み込み中")
                case .loaded:
                    ContentUnavailableView("協賛者はいません", systemImage: "person.3")
                case .failed(let message):
                    ContentUnavailableView {
                        Label("協賛者一覧を読み込めません", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("再試行", action: onRetry)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            Spacer(minLength: 20)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var creditsList: some View {
        List {
            if let festivalEditionLabel {
                Section {
                    Text(festivalEditionLabel)
                        .foregroundStyle(.secondary)
                }
            }

            if case .loading = status {
                Section {
                    ProgressView("更新中")
                }
            } else if case .failed(let message) = status {
                Section {
                    LabeledContent("更新できませんでした", value: message)
                    Button("再試行", action: onRetry)
                }
            }

            ForEach(SponsorshipPlan.allCasesForCredits, id: \.self) { plan in
                let planCredits = credits.filter { $0.plan == plan }
                if !planCredits.isEmpty {
                    Section(plan.creditsTitle) {
                        ForEach(planCredits) { credit in
                            Text(credit.name)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var festivalEditionHeader: some View {
        if let festivalEditionLabel {
            Text(festivalEditionLabel)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var festivalEditionLabel: String? {
        guard !festivalName.isEmpty else { return nil }
        guard let editionYear else { return festivalName }
        return "\(festivalName)・\(editionYear)年度"
    }
}

private extension SponsorshipPlan {
    static var allCasesForCredits: [Self] { [.platinum, .gold, .silver] }

    var creditsTitle: String {
        switch self {
        case .platinum: "Platinum"
        case .gold: "Gold"
        case .silver: "Silver"
        }
    }
}

#Preview("空・エラー") {
    SponsorshipCreditsContentView(
        festivalName: "テスト祭典",
        editionYear: 2026,
        credits: [],
        status: .failed("Not Found"),
        onRetry: {}
    )
}

#Preview("協賛者20名") {
    SponsorshipCreditsContentView(
        festivalName: "テスト祭典",
        editionYear: 2026,
        credits: sponsorshipCreditsPreviewData(),
        status: .loaded,
        onRetry: {}
    )
}

private func sponsorshipCreditsPreviewData() -> [PublicSponsorshipCredit] {
    (0..<20).map { index in
        let plan: SponsorshipPlan
        switch index {
        case 0..<2: plan = .platinum
        case 2..<6: plan = .gold
        default: plan = .silver
        }
        return PublicSponsorshipCredit(
            id: "credit-\(index)",
            name: "協賛者 \(index + 1)",
            plan: plan
        )
    }
}
