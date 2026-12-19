import Foundation
import Testing
@testable import Shared

struct PointValidationTests {
    @Test("関連付けのないPointに残った時刻は単調増加判定から除外する")
    func 関連付けのないPointの時刻を無視する() {
        var unusedTimePoint = point("unused-time", index: 1)
        unusedTimePoint.time = .init(hour: 11, minute: 30)
        let points = [
            point("start", index: 0, time: .init(hour: 9, minute: 0), anchor: .start),
            unusedTimePoint,
            point(
                "checkpoint",
                index: 2,
                time: .init(hour: 11, minute: 15),
                checkpointId: "checkpoint"
            ),
            point("end", index: 3, time: .init(hour: 12, minute: 0), anchor: .end)
        ]

        #expect(points[1].time == .init(hour: 11, minute: 30))
        #expect(points.normalized()[1].time == nil)
        #expect(throws: Never.self) { try points.validate() }
    }

    @Test("関連付けのあるPoint同士の時刻逆転は検出する")
    func 関連付けのあるPointの時刻逆転を検出する() {
        let points = [
            point("start", index: 0, time: .init(hour: 9, minute: 0), anchor: .start),
            point(
                "checkpoint",
                index: 1,
                time: .init(hour: 11, minute: 30),
                checkpointId: "checkpoint"
            ),
            point(
                "performance",
                index: 2,
                time: .init(hour: 11, minute: 15),
                performanceId: "performance"
            ),
            point("end", index: 3, time: .init(hour: 12, minute: 0), anchor: .end)
        ]

        #expect(throws: Point.Error.self) { try points.validate() }
    }

    @Test("本部のPoint配列は出発・到着Anchorなしでも検証できる")
    func festivalPointsCanOmitAnchors() throws {
        let points = [point("first", index: 0), point("last", index: 1)]

        try points.validate(owner: .festival)
        #expect(throws: Point.Error.self) { try points.validate(owner: .district) }
    }

    @Test("本部のPoint配列でも存在するAnchorの位置と重複を検証する")
    func festivalPointsValidateOptionalAnchors() {
        let startNotFirst = [
            point("first", index: 0),
            point("start", index: 1, time: .init(hour: 9, minute: 0), anchor: .start)
        ]
        #expect(throws: Point.Error.self) { try startNotFirst.validate(owner: .festival) }

        let endNotLast = [
            point("end", index: 0, time: .init(hour: 9, minute: 0), anchor: .end),
            point("last", index: 1)
        ]
        #expect(throws: Point.Error.self) { try endNotLast.validate(owner: .festival) }

        let duplicateStarts = [
            point("start-1", index: 0, time: .init(hour: 9, minute: 0), anchor: .start),
            point("start-2", index: 1, time: .init(hour: 9, minute: 30), anchor: .start)
        ]
        #expect(throws: Point.Error.self) { try duplicateStarts.validate(owner: .festival) }

        let duplicateEnds = [
            point("end-1", index: 0, time: .init(hour: 9, minute: 0), anchor: .end),
            point("end-2", index: 1, time: .init(hour: 9, minute: 30), anchor: .end)
        ]
        #expect(throws: Point.Error.self) { try duplicateEnds.validate(owner: .festival) }
    }

    @Test("Point単体の関連項目と時刻の不整合を検出する")
    func pointValidationRejectsInvalidRelations() {
        let multipleRelations = point(
            "multiple",
            index: 0,
            time: .init(hour: 9, minute: 0),
            checkpointId: "checkpoint",
            performanceId: "performance"
        )
        #expect(throws: Point.Error.self) { try multipleRelations.validate() }

        let missingCheckpointTime = point("checkpoint", index: 0, checkpointId: "checkpoint")
        #expect(throws: Point.Error.self) { try missingCheckpointTime.validate() }

        let missingAnchorTime = point("anchor", index: 0, anchor: .start)
        #expect(throws: Point.Error.self) { try missingAnchorTime.validate() }

        #expect(throws: Never.self) { try point("plain", index: 0).validate() }
    }

    @Test("PointのValidationエラーが既存の表示文言を返す")
    func validationErrorsHaveDescriptions() {
        let sample = point("sample", index: 0)
        let errors: [Point.Error] = [
            .multiplePointRelations(sample),
            .missingTimeForCheckpoint(sample),
            .missingTimeForAnchor(sample),
            .multipleStartAnchors,
            .multipleEndAnchors,
            .startAnchorNotFirst,
            .endAnchorNotLast,
            .nonMonotonicTime,
            .unknown("unknown")
        ]

        #expect(errors.allSatisfy { $0.errorDescription != nil })
    }

    @Test("Pointの正規化、並べ替え、再採番を維持する")
    func normalizationOrderingAndReindexing() {
        var unusedTimePoint = point("unused", index: 1)
        unusedTimePoint.time = .init(hour: 10, minute: 0)
        let checkpoint = point("checkpoint", index: 2, time: .init(hour: 11, minute: 0), checkpointId: "cp")

        #expect(unusedTimePoint.normalized().time == nil)
        #expect(checkpoint.normalized().time == checkpoint.time)
        #expect(point("first", index: 0) < point("second", index: 1))

        let reindexedPoints = [point("second", index: 4), point("first", index: 8)].reindexed()
        #expect(reindexedPoints.map(\.index) == [0, 1])
        #expect([unusedTimePoint, checkpoint].normalized()[0].time == nil)

        let passages = [
            RoutePassage(id: "second", routeId: "route", order: 4),
            RoutePassage(id: "first", routeId: "route", order: 8)
        ].reindexed()
        #expect(passages.map(\.order) == [0, 1])
    }

    private func point(
        _ id: String,
        index: Int,
        time: SimpleTime? = nil,
        checkpointId: Checkpoint.ID? = nil,
        performanceId: Performance.ID? = nil,
        anchor: Anchor? = nil,
        owner: Point.Owner = .district
    ) -> Point {
        Point(
            id: id,
            routeId: "route",
            coordinate: Coordinate(latitude: 35, longitude: 139),
            time: time,
            checkpointId: checkpointId,
            performanceId: performanceId,
            anchor: anchor,
            index: index,
            owner: owner
        )
    }
}
