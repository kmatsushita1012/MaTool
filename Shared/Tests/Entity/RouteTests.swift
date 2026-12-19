import Foundation
import Testing
@testable import Shared

struct RouteTests {
    @Test("関連付けのないPointを時刻付きで生成した場合は時刻をnilにする")
    func 関連付けのないPoint生成時に時刻をnilにする() {
        let point = point("unused-time", index: 0, time: .init(hour: 11, minute: 30))

        #expect(point.time == nil)
    }

    @Test("Pointのnilの時刻と関連付けをJSONでnullとしてエンコードする")
    func nilの時刻と関連付けをnullとしてエンコードする() throws {
        let point = point("point", index: 0)
        let data = try JSONEncoder().encode(point)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(object["time"] is NSNull)
        #expect(object["checkpointId"] is NSNull)
        #expect(object["performanceId"] is NSNull)
        #expect(object["anchor"] is NSNull)
    }

    @Test("ownerのない旧Pointは町所有としてdecodeされ、新しいownerはencodeされる")
    func pointOwnerCompatibility() throws {
        let source = point("point", index: 0, owner: .festival)
        let encoded = try JSONEncoder().encode(source)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object["owner"] as? String == "festival")
        #expect(try JSONDecoder().decode(Point.self, from: encoded).owner == .festival)
        #expect(
            Point(id: "default", routeId: "route", coordinate: .init(latitude: 0, longitude: 0)).owner == .district
        )

        object.removeValue(forKey: "owner")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let legacyPoint = try JSONDecoder().decode(Point.self, from: legacyData)

        #expect(legacyPoint.owner == .district)
        #expect(legacyPoint.id == source.id)
        #expect(legacyPoint.coordinate == source.coordinate)
    }

    @Test("ownerのない旧RoutePassageは町所有としてdecodeされる")
    func routePassageOwnerCompatibility() throws {
        let source = RoutePassage(
            id: "passage",
            routeId: "route",
            districtId: "district",
            memo: "休憩",
            order: 2,
            owner: .festival
        )
        let encoded = try JSONEncoder().encode(source)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object["owner"] as? String == "festival")
        #expect(try JSONDecoder().decode(RoutePassage.self, from: encoded).owner == .festival)
        #expect(RoutePassage(id: "default", routeId: "route").owner == .district)

        object.removeValue(forKey: "owner")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let legacyPassage = try JSONDecoder().decode(RoutePassage.self, from: legacyData)

        #expect(legacyPassage.owner == .district)
        #expect(legacyPassage.districtId == source.districtId)
        #expect(legacyPassage.memo == source.memo)
        #expect(legacyPassage.order == source.order)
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
