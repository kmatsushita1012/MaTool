import Foundation
import Testing
@testable import Shared

struct EntityCopyTests {
    @Test("Route複製時に新しいIDと指定された所属を使い他の属性を維持する")
    func route複製で属性を維持する() {
        let source = Route(
            id: "source-route",
            districtId: "source-district",
            periodId: "source-period",
            visibility: .admin,
            description: "description"
        )

        let copied = source.copyWith(districtId: "copied-district", periodId: "copied-period")

        #expect(copied.id != source.id)
        #expect(copied.districtId == "copied-district")
        #expect(copied.periodId == "copied-period")
        #expect(copied.visibility == source.visibility)
        #expect(copied.description == source.description)
    }

    @Test
    func point複製時に境界属性を保持する() {
        let sourceRouteId = "source-route"
        let copiedRouteId = "copied-route"
        let source = Point(
            id: "source-point",
            routeId: sourceRouteId,
            coordinate: Coordinate(latitude: 35.0, longitude: 139.0),
            index: 3,
            isBoundary: true,
            owner: .festival
        )

        let copied = [source].copyWith(routeId: copiedRouteId)[0]

        #expect(copied.id != source.id)
        #expect(copied.routeId == copiedRouteId)
        #expect(copied.coordinate == source.coordinate)
        #expect(copied.index == source.index)
        #expect(copied.owner == .festival)
        #expect(copied.isBoundary)

        let reowned = source.copyWith(routeId: copiedRouteId, owner: .district)
        #expect(reowned.id != source.id)
        #expect(reowned.routeId == copiedRouteId)
        #expect(reowned.owner == .district)

        let reownedArray = [source].copyWith(routeId: copiedRouteId, owner: .district)
        #expect(reownedArray.count == 1)
        #expect(reownedArray[0].owner == .district)
    }

    @Test("Passage複製時にownerを維持し、必要に応じて変更できる")
    func passage複製で所有権を維持または変更する() {
        let source = RoutePassage(
            id: "source-passage",
            routeId: "source-route",
            districtId: "district",
            memo: "休憩",
            order: 4,
            owner: .festival
        )

        let copied = source.copyWith(routeId: "copied-route")
        #expect(copied.id != source.id)
        #expect(copied.routeId == "copied-route")
        #expect(copied.districtId == source.districtId)
        #expect(copied.memo == source.memo)
        #expect(copied.order == source.order)
        #expect(copied.owner == .festival)

        let reowned = source.copyWith(routeId: "copied-route", owner: .district)
        #expect(reowned.owner == .district)

        let reownedArray = [source].copyWith(routeId: "copied-route", owner: .district)
        #expect(reownedArray.count == 1)
        #expect(reownedArray[0].owner == .district)
    }
}
