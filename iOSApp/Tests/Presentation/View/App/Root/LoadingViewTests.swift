import SwiftUI
import Testing
@testable import iOSApp

struct LoadingViewTests {
    @Test("行の実測高さと余白に収まる最大行数を選ぶ")
    func fittingRowsUseMeasuredHeightsAndSpacing() {
        let layout = SponsorshipCreditsGridLayout()
        let measuredHeights: [CGFloat] = [20, 20, 40, 10]
        var measuredRows: [Int] = []

        let fittingHeights = layout.fittingRowHeights(rowCount: measuredHeights.count, availableHeight: 48) { row in
            measuredRows.append(row)
            return measuredHeights[row]
        }

        #expect(fittingHeights == [20, 20])
        #expect(measuredRows == [0, 1, 2])
    }

    @Test("高さ制約がない場合は全行を選ぶ")
    func fittingRowsWithoutHeightLimitUsesAllRows() {
        let layout = SponsorshipCreditsGridLayout()
        let measuredHeights: [CGFloat] = [20, 20, 40]

        #expect(
            layout.fittingRowHeights(rowCount: measuredHeights.count, availableHeight: nil) { measuredHeights[$0] }
                == measuredHeights
        )
    }

    @Test("先頭行も収まらない場合は何も表示しない")
    func fittingRowsRemainEmptyWhenFirstDoesNotFit() {
        let layout = SponsorshipCreditsGridLayout()
        let measuredHeights: [CGFloat] = [20, 20]

        #expect(
            layout.fittingRowHeights(rowCount: measuredHeights.count, availableHeight: 19) { measuredHeights[$0] }
                .isEmpty
        )
    }
}
