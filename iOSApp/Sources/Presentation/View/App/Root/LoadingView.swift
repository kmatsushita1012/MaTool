//
//  LoadingView.swift
//  MaTool
//
//  Created by 松下和也 on 2026/02/25.
//

import SwiftUI
import Shared

struct LoadingView: View {
    var sponsorshipCredits: [PublicSponsorshipCredit] = []

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image("LaunchImage")
            HStack {
                Text("読み込み中")
                    .font(.title)
                    .foregroundStyle(.secondary)
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(.secondary)
            }
            Spacer(minLength: 8)
            if !sponsorshipCredits.isEmpty {
                ViewThatFits(in: .vertical) {
                    ForEach((1...sponsorshipCredits.count).reversed(), id: \.self) { count in
                        creditsGrid(Array(sponsorshipCredits.prefix(count)))
                    }
                    EmptyView()
                }
            }
        }
        .padding()
        .background {
            Image("OnboardingBackground")
                .resizable()
                .scaledToFill()
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func creditsGrid(_ credits: [PublicSponsorshipCredit]) -> some View {
        Grid(horizontalSpacing: 16, verticalSpacing: 8) {
            ForEach(0..<((credits.count + 1) / 2), id: \.self) { row in
                GridRow {
                    Text(credits[row * 2].name)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if row * 2 + 1 < credits.count {
                        Text(credits[row * 2 + 1].name)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview("Loading・協賛者24名") {
    LoadingView(sponsorshipCredits: loadingSponsorshipCreditsPreviewData())
        .frame(width: 393, height: 852)
}

private func loadingSponsorshipCreditsPreviewData() -> [PublicSponsorshipCredit] {
    (0..<24).map { index in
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
