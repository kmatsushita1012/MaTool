import Foundation
import Shared
import Testing
@testable import Backend

struct LocationPublicAccessTest {
    @Test("公開開始・終了境界を次の表示切替時刻として返す")
    func nextVisibilityTransitionIncludesBothBoundaries() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let period = Period(
            editionId: "edition-1",
            date: .from(now),
            start: .init(hour: 10, minute: 0),
            end: .init(hour: 11, minute: 0)
        )
        let periods = [period]
        let range = try #require(LocationPublicAccess.publicRange(for: period.date, periods: periods))

        #expect(
            LocationPublicAccess.nextVisibilityTransition(
                after: range.lowerBound.addingTimeInterval(-1), periods: periods) == range.lowerBound)
        #expect(
            LocationPublicAccess.nextVisibilityTransition(
                after: range.lowerBound.addingTimeInterval(1), periods: periods) == range.upperBound)
        #expect(LocationPublicAccess.isPublic(now: range.lowerBound, periods: periods))
        #expect(LocationPublicAccess.isPublic(now: range.upperBound, periods: periods))
        #expect(!LocationPublicAccess.isPublic(now: range.upperBound.addingTimeInterval(1), periods: periods))
        #expect(
            LocationPublicAccess.nextVisibilityTransition(
                after: range.upperBound.addingTimeInterval(1), periods: periods) == nil)
    }
}
