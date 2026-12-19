import Testing
@testable import Shared

struct RouteValidationTests {
    @Test("線分への投影で座標と進行位置を返し、退化線分は拒否する")
    func projectionReturnsCoordinateAndProgress() throws {
        let projection = try #require(
            projectCoordinate(
                Coordinate(latitude: 0.1, longitude: 0.5),
                ontoSegmentFrom: Coordinate(latitude: 0, longitude: 0),
                to: Coordinate(latitude: 0, longitude: 1)
            )
        )

        #expect(projection.coordinate == Coordinate(latitude: 0, longitude: 0.5))
        #expect(projection.progress == 0.5)

        let outsideProjection = try #require(
            projectCoordinate(
                Coordinate(latitude: 0, longitude: 1.1),
                ontoSegmentFrom: Coordinate(latitude: 0, longitude: 0),
                to: Coordinate(latitude: 0, longitude: 1)
            )
        )
        #expect(outsideProjection.progress > 1)
        #expect(
            projectCoordinate(
                Coordinate(latitude: 0, longitude: 0),
                ontoSegmentFrom: Coordinate(latitude: 0, longitude: 0),
                to: Coordinate(latitude: 0, longitude: 0)
            ) == nil)
    }

    @Test("線分上のPointを進行順に並べ、端点と同一座標の順序を維持する")
    func pointOrderingPreservesTiesAndAcceptsEndpoints() throws {
        let points = [
            point("late", index: 0, latitude: 0, longitude: 0.8),
            point("first-duplicate", index: 1, latitude: 0, longitude: 0.5),
            point("second-duplicate", index: 2, latitude: 0, longitude: 0.5),
            point("start", index: 3, latitude: 0, longitude: 0),
            point("end", index: 4, latitude: 0, longitude: 1)
        ]

        let ordered = try #require(
            orderPointsAlongSegment(
                points,
                from: Coordinate(latitude: 0, longitude: 0),
                to: Coordinate(latitude: 0, longitude: 1)
            )
        )

        #expect(ordered.map(\.id) == ["start", "first-duplicate", "second-duplicate", "late", "end"])
        #expect(
            orderPointsAlongSegment([], from: .init(latitude: 0, longitude: 1), to: .init(latitude: 0, longitude: 1))
                == [])
        #expect(
            orderPointsAlongSegment(
                points, from: .init(latitude: 0, longitude: 1), to: .init(latitude: 0, longitude: 1)) == nil)
    }

    @Test("線分上の誤差許容値と線分外の座標を判定する")
    func pointOrderingValidatesToleranceAndSegmentBounds() {
        let start = Coordinate(latitude: 0, longitude: 0)
        let end = Coordinate(latitude: 0, longitude: 1)
        let nearLine = [point("near", index: 0, latitude: 1e-9, longitude: 0.5)]
        let farFromLine = [point("far", index: 0, latitude: 1e-7, longitude: 0.5)]
        let beyondEnd = [point("outside", index: 0, latitude: 0, longitude: 1.01)]

        #expect(orderPointsAlongSegment(nearLine, from: start, to: end, tolerance: 1e-8) != nil)
        #expect(orderPointsAlongSegment(farFromLine, from: start, to: end, tolerance: 1e-8) == nil)
        #expect(orderPointsAlongSegment(beyondEnd, from: start, to: end) == nil)
        #expect(orderPointsAlongSegment(nearLine, from: start, to: end, tolerance: -1) == nil)
    }

    @Test("固定Point区間は0件または1件の本部Pointなら自由区間として扱う")
    func fixedPointSectionRequiresTwoFestivalPoints() {
        let districtPoints = [
            point("district-1", index: 0, latitude: 20, longitude: 20),
            point("district-2", index: 1, latitude: 30, longitude: 30)
        ]
        let oneFestivalPoint =
            districtPoints + [point("festival", index: 2, latitude: 0, longitude: 0, owner: .festival)]

        #expect(validateFixedRoutePoints(districtPoints))
        #expect(validateFixedRoutePoints(oneFestivalPoint))
    }

    @Test("固定Point区間は隣接本部Point間の線分上にあり順序が保たれる")
    func fixedPointSectionValidatesLineAndOrder() {
        let valid = [
            point("after", index: 6, latitude: 15, longitude: 15),
            point("late", index: 3, latitude: 0, longitude: 0.75),
            point("same-1", index: 2, latitude: 0, longitude: 0.5),
            point("same-2", index: 1, latitude: 0, longitude: 0.5),
            point("festival-end", index: 5, latitude: 0, longitude: 1, owner: .festival),
            point("festival-start", index: 0, latitude: 0, longitude: 0, owner: .festival),
            point("before", index: -1, latitude: 10, longitude: 10)
        ]
        #expect(validateFixedRoutePoints(valid))

        let outsideLine = [
            point("festival-start", index: 0, latitude: 0, longitude: 0, owner: .festival),
            point("outside", index: 1, latitude: 0.01, longitude: 0.5),
            point("festival-end", index: 2, latitude: 0, longitude: 1, owner: .festival)
        ]
        #expect(!validateFixedRoutePoints(outsideLine))

        let outsideSegment = [
            point("festival-start", index: 0, latitude: 0, longitude: 0, owner: .festival),
            point("outside", index: 1, latitude: 0, longitude: 1.01),
            point("festival-end", index: 2, latitude: 0, longitude: 1, owner: .festival)
        ]
        #expect(!validateFixedRoutePoints(outsideSegment))

        let reversed = [
            point("festival-start", index: 0, latitude: 0, longitude: 0, owner: .festival),
            point("late", index: 1, latitude: 0, longitude: 0.75),
            point("early", index: 2, latitude: 0, longitude: 0.25),
            point("festival-end", index: 3, latitude: 0, longitude: 1, owner: .festival)
        ]
        #expect(!validateFixedRoutePoints(reversed))
    }

    @Test("複数の固定区間をそれぞれ検証し、退化線分内のPointを拒否する")
    func multipleFixedPointSectionsAreValidated() {
        let multipleSections = [
            point("festival-1", index: 0, latitude: 0, longitude: 0, owner: .festival),
            point("district-1", index: 1, latitude: 0, longitude: 0.5),
            point("festival-2", index: 2, latitude: 0, longitude: 1, owner: .festival),
            point("district-2", index: 3, latitude: 1, longitude: 1.5),
            point("festival-3", index: 4, latitude: 2, longitude: 2, owner: .festival)
        ]
        #expect(validateFixedRoutePoints(multipleSections))

        let degenerateSection = [
            point("festival-1", index: 0, latitude: 0, longitude: 0, owner: .festival),
            point("district", index: 1, latitude: 0, longitude: 0),
            point("festival-2", index: 2, latitude: 0, longitude: 0, owner: .festival)
        ]
        #expect(!validateFixedRoutePoints(degenerateSection))
    }

    @Test("固定Passage区間では町所有のdistrict参照を禁止し前後は許可する")
    func fixedPassageSectionRestrictsDistrictReferences() {
        let valid = [
            passage("after", order: 4, districtId: "after-district"),
            passage("inside-free-text", order: 2, memo: "休憩"),
            passage("festival-end", order: 3, districtId: "festival-end", owner: .festival),
            passage("before", order: 0, districtId: "before-district"),
            passage("festival-start", order: 1, districtId: "festival-start", owner: .festival)
        ]
        #expect(validateFixedRoutePassages(valid))

        let districtReferenceInside = valid.map { item in
            item.id == "inside-free-text"
                ? RoutePassage(
                    id: item.id,
                    routeId: item.routeId,
                    districtId: "district",
                    memo: item.memo,
                    order: item.order,
                    owner: item.owner
                )
                : item
        }
        #expect(!validateFixedRoutePassages(districtReferenceInside))
    }

    @Test("Passageが0件または本部Passageが1件ならdistrict参照を制限しない")
    func fixedPassageSectionRequiresTwoFestivalPassages() {
        let districtPassage = passage("district", order: 0, districtId: "district")
        let oneFestivalPassage = [
            districtPassage,
            passage("festival", order: 1, districtId: "festival", owner: .festival)
        ]

        #expect(validateFixedRoutePassages([]))
        #expect(validateFixedRoutePassages([districtPassage]))
        #expect(validateFixedRoutePassages(oneFestivalPassage))
    }

    @Test("既存Pointは同一IDのowner変更を拒否する")
    func existingPointOwnersCannotChange() {
        let original = [
            point("district", index: 0, latitude: 0, longitude: 0),
            point("festival", index: 1, latitude: 0, longitude: 1, owner: .festival)
        ]
        let editedWithoutOwnerChange = [
            point("district", index: 3, latitude: 1, longitude: 1),
            point("festival", index: 4, latitude: 1, longitude: 2, owner: .festival)
        ]
        let districtChangedToFestival = [
            point("district", index: 0, latitude: 0, longitude: 0, owner: .festival),
            original[1]
        ]
        let festivalChangedToDistrict = [
            original[0],
            point("festival", index: 1, latitude: 0, longitude: 1)
        ]

        #expect(validatePointOwnersUnchanged(original: original, updated: editedWithoutOwnerChange))
        #expect(!validatePointOwnersUnchanged(original: original, updated: districtChangedToFestival))
        #expect(!validatePointOwnersUnchanged(original: original, updated: festivalChangedToDistrict))
    }

    @Test("新しいIDのコピーはownerを変えられ、削除も許可する")
    func newPointIDsMayUseDifferentOwners() {
        let original = [point("district", index: 0, latitude: 0, longitude: 0)]
        let festivalCopy = point("festival-copy", index: 1, latitude: 0, longitude: 1, owner: .festival)

        #expect(validatePointOwnersUnchanged(original: original, updated: [original[0], festivalCopy]))
        #expect(validatePointOwnersUnchanged(original: original, updated: []))
        #expect(validatePointOwnersUnchanged(original: [], updated: [festivalCopy]))
    }

    @Test("既存の本部Pointの相対順序を維持する")
    func existingFestivalPointOrderCannotChange() {
        let original = [
            point("festival-start", index: 0, latitude: 0, longitude: 0, owner: .festival),
            point("district", index: 1, latitude: 0, longitude: 0.5),
            point("festival-end", index: 2, latitude: 0, longitude: 1, owner: .festival)
        ]
        let unchangedWithNewFestivalPoint = [
            point("festival-start", index: 0, latitude: 0, longitude: 0, owner: .festival),
            point("new-festival", index: 1, latitude: 0, longitude: 0.25, owner: .festival),
            point("district", index: 2, latitude: 0, longitude: 0.75),
            point("festival-end", index: 3, latitude: 0, longitude: 1, owner: .festival)
        ]
        let reordered = [
            point("festival-end", index: 0, latitude: 0, longitude: 1, owner: .festival),
            point("festival-start", index: 1, latitude: 0, longitude: 0, owner: .festival)
        ]

        #expect(validateFestivalPointOrderUnchanged(original: original, updated: unchangedWithNewFestivalPoint))
        #expect(validateFixedRoutePoints(reordered))
        #expect(!validateFestivalPointOrderUnchanged(original: original, updated: reordered))
    }

    @Test("既存の本部Passageの相対順序を維持する")
    func existingFestivalPassageOrderCannotChange() {
        let original = [
            passage("festival-start", order: 0, owner: .festival),
            passage("festival-end", order: 1, owner: .festival)
        ]
        let unchangedWithNewFestivalPassage = [
            passage("festival-start", order: 0, owner: .festival),
            passage("new-festival", order: 1, owner: .festival),
            passage("festival-end", order: 2, owner: .festival)
        ]
        let reordered = [
            passage("festival-end", order: 0, owner: .festival),
            passage("festival-start", order: 1, owner: .festival)
        ]

        #expect(validateFestivalPassageOrderUnchanged(original: original, updated: unchangedWithNewFestivalPassage))
        #expect(validateFixedRoutePassages(reordered))
        #expect(!validateFestivalPassageOrderUnchanged(original: original, updated: reordered))
    }

    private func point(
        _ id: String,
        index: Int,
        latitude: Double,
        longitude: Double,
        owner: Point.Owner = .district
    ) -> Point {
        Point(
            id: id,
            routeId: "route",
            coordinate: Coordinate(latitude: latitude, longitude: longitude),
            index: index,
            owner: owner
        )
    }

    private func passage(
        _ id: String,
        order: Int,
        districtId: District.ID? = nil,
        memo: String? = nil,
        owner: RoutePassage.Owner = .district
    ) -> RoutePassage {
        RoutePassage(
            id: id,
            routeId: "route",
            districtId: districtId,
            memo: memo,
            order: order,
            owner: owner
        )
    }
}
