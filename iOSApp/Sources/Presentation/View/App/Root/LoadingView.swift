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
                creditsGrid(sponsorshipCredits)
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
        SponsorshipCreditsGridLayout {
            ForEach(credits, id: \.id) { credit in
                Text(credit.name)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

struct SponsorshipCreditsGridLayout: Layout {
    private let horizontalSpacing: CGFloat = 16
    private let verticalSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard !subviews.isEmpty else { return .zero }

        let width = proposal.width ?? idealWidth(of: subviews)
        let columnWidth = max((width - horizontalSpacing) / 2, 0)
        let rowHeights = fittingRowHeights(
            rowCount: (subviews.count + 1) / 2,
            availableHeight: proposal.height
        ) { row in
            rowHeight(in: subviews, at: row, columnWidth: columnWidth)
        }
        let rowCount = rowHeights.count
        let height =
            rowHeights.prefix(rowCount).reduce(CGFloat.zero, +)
            + CGFloat(max(rowCount - 1, 0)) * verticalSpacing

        return CGSize(width: width, height: height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Cache
    ) {
        guard !subviews.isEmpty else { return }

        let columnWidth = max((bounds.width - horizontalSpacing) / 2, 0)
        let measuredRowHeights = fittingRowHeights(
            rowCount: (subviews.count + 1) / 2,
            availableHeight: bounds.height
        ) { row in
            rowHeight(in: subviews, at: row, columnWidth: columnWidth)
        }
        let rowCount = measuredRowHeights.count
        var rowOriginY = bounds.minY

        for row in 0..<rowCount {
            let leftIndex = row * 2
            let rowHeight = measuredRowHeights[row]
            let leftSize = subviews[leftIndex].sizeThatFits(ProposedViewSize(width: columnWidth, height: nil))
            subviews[leftIndex].place(
                at: CGPoint(x: bounds.minX, y: rowOriginY + (rowHeight - leftSize.height) / 2),
                proposal: ProposedViewSize(width: columnWidth, height: nil)
            )

            let rightIndex = leftIndex + 1
            if rightIndex < subviews.count {
                let rightSize = subviews[rightIndex].sizeThatFits(ProposedViewSize(width: columnWidth, height: nil))
                subviews[rightIndex].place(
                    at: CGPoint(
                        x: bounds.minX + columnWidth + horizontalSpacing,
                        y: rowOriginY + (rowHeight - rightSize.height) / 2
                    ),
                    proposal: ProposedViewSize(width: columnWidth, height: nil)
                )
            }

            rowOriginY += rowHeight + verticalSpacing
        }
    }

    func fittingRowHeights(
        rowCount: Int,
        availableHeight: CGFloat?,
        measuringRowAt: (Int) -> CGFloat
    ) -> [CGFloat] {
        let heightLimit = availableHeight.flatMap { $0.isFinite ? $0 : nil }
        var fittingRowHeights: [CGFloat] = []
        var usedHeight: CGFloat = 0

        for index in 0..<rowCount {
            let rowHeight = measuringRowAt(index)
            let nextHeight = usedHeight + (index == 0 ? 0 : verticalSpacing) + rowHeight
            if let heightLimit, nextHeight > heightLimit { break }

            fittingRowHeights.append(rowHeight)
            usedHeight = nextHeight
        }

        return fittingRowHeights
    }

    private func rowHeight(in subviews: Subviews, at row: Int, columnWidth: CGFloat) -> CGFloat {
        let leftHeight = subviews[row * 2].sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height
        let rightIndex = row * 2 + 1
        let rightHeight =
            rightIndex < subviews.count
            ? subviews[rightIndex].sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height
            : 0
        return max(leftHeight, rightHeight)
    }

    private func idealWidth(of subviews: Subviews) -> CGFloat {
        var leftColumnWidth: CGFloat = 0
        var rightColumnWidth: CGFloat = 0

        for (index, subview) in subviews.enumerated() {
            let width = subview.sizeThatFits(.unspecified).width
            if index.isMultiple(of: 2) {
                leftColumnWidth = max(leftColumnWidth, width)
            } else {
                rightColumnWidth = max(rightColumnWidth, width)
            }
        }

        return leftColumnWidth + horizontalSpacing + rightColumnWidth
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
