import Dependencies
import Foundation
import Shared
import Testing
@testable import Backend

struct RouteUsecaseTest {
    @Test("履歴は日付の年ではなくEditionの年度で選択して関連付ける")
    func history_過去Editionのルートを返す() async throws {
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let current = Edition(id: "current", festivalId: district.festivalId, year: 2026)
        let old = Edition(id: "old", festivalId: district.festivalId, year: 2025)
        let future = Edition(id: "future", festivalId: district.festivalId, year: 2027)
        let period = Period.mock(id: "period", editionId: old.id, date: .init(year: 2026, month: 1, day: 1))
        let route = Route.mock(id: "route", districtId: district.id, periodId: period.id)
        let subject = make(
            routeRepository: .init(queryByEditionHandler: { _, editionId in
                #expect(editionId == old.id)
                return [route, .mock(id: "orphan", districtId: district.id, periodId: "missing")]
            }),
            periodRepository: .init(queryByEditionHandler: { _ in [period] }),
            districtRepository: .init(getHandler: { _ in district }),
            editionRepository: EditionRepositorySpy(
                getHandler: { _ in current }, queryHandler: { _ in [future, old, current] })
        )

        let result = try await subject.history(
            districtId: district.id, before: current.id, user: .district(district.id))
        #expect(
            result.editions == [EditionRouteGroup(edition: old, entries: [RouteEntry(period: period, route: route)])])
    }

    @Test("履歴は別地区から参照できない")
    func history_他地区は拒否() async {
        let subject = make()
        await #expect(throws: Error.forbidden("対象地区の権限が必要です。")) {
            _ = try await subject.history(districtId: "district-1", before: "edition", user: .district("district-2"))
        }
    }

    @Test("履歴の基準Editionは地区の祭典に属する必要がある")
    func history_別祭典のEditionは拒否() async {
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let other = Edition(id: "other", festivalId: "festival-2", year: 2026)
        let subject = make(
            districtRepository: .init(getHandler: { _ in district }),
            editionRepository: EditionRepositorySpy(getHandler: { _ in other }))
        await #expect(throws: Error.notFound("指定されたEditionが見つかりません。")) {
            _ = try await subject.history(districtId: district.id, before: other.id, user: .district(district.id))
        }
    }

    @Test("非参加地区の履歴取得はGuest同様403で拒否する")
    func history_非参加地区はGuest相当() async {
        var district = District.mock(id: "district-1", festivalId: "festival-1")
        district.isActive = false
        let editions = EditionRepositorySpy()
        let subject = make(
            districtRepository: .init(getHandler: { _ in district }),
            editionRepository: editions
        )

        await #expect(throws: Error.forbidden("対象地区の権限が必要です。")) {
            _ = try await subject.history(districtId: district.id, before: "edition-1", user: .district(district.id))
        }
        #expect(editions.getCallCount == 0)
    }

    @Test
    func get_正常() async throws {
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let route = Route.mock(id: "route-1", districtId: district.id, periodId: "period-1")
        let point = Point.mock(routeId: route.id, coordinate: .init(latitude: 35, longitude: 139))
        let passage = RoutePassage.mock(routeId: route.id, districtId: district.id)
        var lastCalledRouteId: String?
        let routeRepository = RouteRepositoryMock(getHandler: { id in
            lastCalledRouteId = id
            return route
        })
        let pointRepository = PointRepositoryMock(queryHandler: { _ in [point] })
        let passageRepository = PassageRepositoryMock(queryHandler: { _ in [passage] })

        let subject = make(
            routeRepository: routeRepository,
            districtRepository: .init(getHandler: { _ in district }),
            pointRepository: pointRepository,
            passageRepository: passageRepository
        )

        let result = try await subject.get(id: route.id, user: .guest)

        #expect(result.route == route)
        #expect(result.points == [point])
        #expect(result.passages == [passage])
        #expect(lastCalledRouteId == route.id)
        #expect(routeRepository.getCallCount == 1)
        #expect(pointRepository.queryCallCount == 1)
        #expect(passageRepository.queryCallCount == 1)
    }

    @Test
    func get_異常_ルート未登録() async {
        let subject = make(
            routeRepository: .init(getHandler: { _ in nil })
        )

        await #expect(throws: Error.notFound("指定されたルートが見つかりません")) {
            _ = try await subject.get(id: "route-missing", user: .guest)
        }
    }

    @Test
    func get_異常_非公開ルートをゲスト参照() async {
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let route = Route.mock(id: "route-1", districtId: district.id, periodId: "period-1", visibility: .admin)

        let subject = make(
            routeRepository: .init(getHandler: { _ in route }),
            districtRepository: .init(getHandler: { _ in district })
        )

        await #expect(throws: Error.forbidden("アクセス権限がありせん。このルートは非公開です。")) {
            _ = try await subject.get(id: route.id, user: .guest)
        }
    }

    @Test("非参加地区の町管理者も非公開ルートにはGuestと同じ403になる")
    func get_非参加地区は非公開ルートを参照できない() async {
        var district = District.mock(id: "district-1", festivalId: "festival-1")
        district.isActive = false
        let route = Route.mock(id: "route-1", districtId: district.id, periodId: "period-1", visibility: .admin)
        let subject = make(
            routeRepository: .init(getHandler: { _ in route }),
            districtRepository: .init(getHandler: { _ in district })
        )

        await #expect(throws: Error.forbidden("アクセス権限がありせん。このルートは非公開です。")) {
            _ = try await subject.get(id: route.id, user: .district(district.id))
        }
    }

    @Test
    func get_正常_visibilityRouteで対象外ユーザーの時刻をマスク() async throws {
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let route = Route.mock(id: "route-1", districtId: district.id, periodId: "period-1", visibility: .route)
        let point = Point.mock(
            id: "point-1",
            routeId: route.id,
            coordinate: .init(latitude: 35, longitude: 139),
            time: .init(hour: 10, minute: 30)
        )
        let subject = make(
            routeRepository: .init(getHandler: { _ in route }),
            districtRepository: .init(getHandler: { _ in district }),
            pointRepository: .init(queryHandler: { _ in [point] }),
            passageRepository: .init(queryHandler: { _ in [] })
        )

        let result = try await subject.get(id: route.id, user: .guest)

        #expect(result.points.count == 1)
        #expect(result.points[0].time == nil)
    }

    @Test
    func query_正常_全件取得() async throws {
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let routes = [Route.mock(id: "route-1", districtId: district.id)]
        let repository = RouteRepositoryMock(queryHandler: { _ in routes })
        let subject = make(
            routeRepository: repository,
            districtRepository: .init(getHandler: { _ in district })
        )

        let result = try await subject.query(
            by: district.id, type: .all, now: .init(year: 2026, month: 1, day: 1), user: .guest)

        #expect(result == routes)
        #expect(repository.queryCallCount == 1)
    }

    @Test
    func query_year_指定EditionのRouteだけを返す() async throws {
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let routes = [Route.mock(id: "route-2027", districtId: district.id)]
        let repository = RouteRepositoryMock(
            queryByYearHandler: { _, year in
                #expect(year == 2027)
                return routes
            }
        )
        let subject = make(
            routeRepository: repository,
            districtRepository: .init(getHandler: { _ in district })
        )

        let result = try await subject.query(
            by: district.id, type: .year(2027), now: .init(year: 2026, month: 1, day: 1), user: .guest)

        #expect(result == routes)
        #expect(repository.queryByYearCallCount == 1)
    }

    @Test
    func query_latest_ActiveEditionのRouteを返す() async throws {
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let activeEdition = ActiveEdition(festivalId: district.festivalId, editionId: "edition-2028")
        let edition = Edition(id: "edition-2028", festivalId: district.festivalId, year: 2028)
        let activeRoute = Route.mock(id: "route-active", districtId: district.id)
        let hiddenRoute = Route.mock(id: "route-hidden", districtId: district.id, visibility: .admin)
        let routes = [activeRoute, hiddenRoute]
        let repository = RouteRepositoryMock(
            queryByEditionHandler: { districtId, editionId in
                #expect(districtId == district.id)
                #expect(editionId == activeEdition.editionId)
                return routes
            }
        )
        let subject = make(
            routeRepository: repository,
            districtRepository: .init(getHandler: { _ in district }),
            activeEditionRepository: ActiveEditionRepositorySpy(getHandler: { _ in activeEdition }),
            editionRepository: EditionRepositorySpy(getHandler: { _ in edition })
        )

        let result = try await subject.query(
            by: district.id, type: .latest, now: .init(year: 2026, month: 1, day: 1), user: .guest)

        #expect(result == [activeRoute])
        #expect(repository.queryByEditionCallCount == 1)
    }

    @Test
    func query_latest_有効Editionが未設定なら空配列() async throws {
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let repository = RouteRepositoryMock(queryByEditionHandler: { _, _ in
            Issue.record("route query should not run without an active Edition")
            return []
        })
        let subject = make(
            routeRepository: repository,
            districtRepository: .init(getHandler: { _ in district }),
            activeEditionRepository: ActiveEditionRepositorySpy(),
            editionRepository: EditionRepositorySpy()
        )

        let result = try await subject.query(
            by: district.id,
            type: .latest,
            now: .init(year: 2026, month: 2, day: 1),
            user: .guest
        )

        #expect(result.isEmpty)
        #expect(repository.queryByEditionCallCount == 0)
    }

    @Test
    func query_latest_有効Editionの所属祭典が異なる場合は空配列() async throws {
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let activeEdition = ActiveEdition(festivalId: "festival-1", editionId: "edition-foreign")
        let foreignEdition = Edition(id: activeEdition.editionId, festivalId: "festival-2", year: 2026)
        let repository = RouteRepositoryMock(queryByEditionHandler: { _, _ in
            Issue.record("route query should not run for a foreign Edition")
            return []
        })
        let subject = make(
            routeRepository: repository,
            districtRepository: .init(getHandler: { _ in district }),
            activeEditionRepository: ActiveEditionRepositorySpy(getHandler: { _ in activeEdition }),
            editionRepository: EditionRepositorySpy(getHandler: { _ in foreignEdition })
        )

        let result = try await subject.query(
            by: district.id, type: .latest, now: .init(year: 2026, month: 1, day: 1), user: .guest)

        #expect(result.isEmpty)
        #expect(repository.queryByEditionCallCount == 0)
    }

    @Test
    func post_異常_権限不一致() async {
        let pack = RoutePack.mock(route: .mock(id: "route-1", districtId: "district-1"), points: [], passages: [])
        let subject = make()

        await #expect(throws: Error.unauthorized("アクセス権限がありません")) {
            _ = try await subject.post(districtId: "district-1", pack: pack, user: .guest)
        }
    }

    @Test
    func post_正常() async throws {
        let route = Route.mock(id: "route-1", districtId: "district-1")
        var district = District.mock(id: route.districtId, festivalId: "festival-1")
        let points = [
            Point.mock(id: "p-1", routeId: route.id, index: 0, time: .init(hour: 9, minute: 0), anchor: .start),
            Point.mock(id: "p-2", routeId: route.id, index: 1, time: .init(hour: 10, minute: 0), anchor: .end)
        ]
        let passages = [RoutePassage.mock(id: "pa-1", routeId: route.id, districtId: route.districtId, order: 0)]
        let pack = RoutePack.mock(route: route, points: points, passages: passages)

        let routeRepository = RouteRepositoryMock(postHandler: { $0 })
        let pointRepository = PointRepositoryMock(queryHandler: { _ in [] }, postHandler: { $0 })
        let passageRepository = PassageRepositoryMock(queryHandler: { _ in [] }, postHandler: { $0 })
        let (periodRepository, editionRepository) = writeLockDependencies(for: route, district: district)
        let subject = make(
            routeRepository: routeRepository,
            periodRepository: periodRepository,
            districtRepository: .init(getHandler: { _ in district }),
            pointRepository: pointRepository,
            passageRepository: passageRepository,
            editionRepository: editionRepository
        )

        let result = try await subject.post(districtId: route.districtId, pack: pack, user: .district(route.districtId))

        #expect(result.route == route)
        #expect(result.points.count == 2)
        #expect(result.passages.count == 1)
        #expect(routeRepository.postCallCount == 1)
        #expect(pointRepository.postCallCount == 2)
        #expect(passageRepository.postCallCount == 1)
    }

    @Test("ロック取得前に日程が削除された場合はRouteを保存しない")
    func post_日程削除後は保存しない() async {
        let route = Route.mock(id: "route-1", districtId: "district-1")
        let district = District.mock(id: route.districtId, festivalId: "festival-1")
        let edition = Edition(id: "edition-1", festivalId: district.festivalId, year: 2026)
        let period = Period.mock(id: route.periodId, editionId: edition.id)
        let points = [
            Point.mock(id: "start", routeId: route.id, index: 0, time: .init(hour: 9, minute: 0), anchor: .start),
            Point.mock(id: "end", routeId: route.id, index: 1, time: .init(hour: 10, minute: 0), anchor: .end)
        ]
        var periodExists = true
        let periodRepository = PeriodRepositoryMock(getHandler: { _ in
            periodExists ? period : nil
        })
        let editionRepository = EditionRepositorySpy(
            getHandler: { _ in edition },
            acquireWriteLockHandler: { _, _, editionId, forDeletion in
                #expect(!forDeletion)
                periodExists = false
                return EditionWriteLock(editionId: editionId, token: "route-lock")
            }
        )
        let routeRepository = RouteRepositoryMock(postHandler: { $0 })
        let subject = make(
            routeRepository: routeRepository,
            periodRepository: periodRepository,
            districtRepository: .init(getHandler: { _ in district }),
            editionRepository: editionRepository
        )

        await #expect(throws: Error.conflict("ルートに紐づくEditionを特定できません。")) {
            _ = try await subject.post(
                districtId: route.districtId,
                pack: .mock(route: route, points: points, passages: []),
                user: .district(route.districtId)
            )
        }

        #expect(periodRepository.getCallCount == 2)
        #expect(routeRepository.postCallCount == 0)
        #expect(editionRepository.releasedLocks.count == 1)
    }

    @Test("非参加地区のRoute更新は全操作で401となり副作用を起こさない")
    func updates_非参加地区は401で拒否() async {
        var district = District.mock(id: "district-1", festivalId: "festival-1")
        district.isActive = false
        let route = Route.mock(id: "route-1", districtId: district.id)
        let routeRepository = RouteRepositoryMock(getHandler: { _ in route })
        let pointRepository = PointRepositoryMock()
        let passageRepository = PassageRepositoryMock()
        let subject = make(
            routeRepository: routeRepository,
            districtRepository: .init(getHandler: { _ in district }),
            pointRepository: pointRepository,
            passageRepository: passageRepository
        )
        let pack = RoutePack.mock(route: route, points: [], passages: [])

        await #expect(throws: Error.unauthorized("アクセス権限がありません")) {
            _ = try await subject.post(districtId: district.id, pack: pack, user: .district(district.id))
        }
        await #expect(throws: Error.unauthorized("アクセス権限がありません")) {
            _ = try await subject.put(id: route.id, pack: pack, user: .district(district.id))
        }
        await #expect(throws: Error.unauthorized("アクセス権限がありません")) {
            try await subject.delete(id: route.id, user: .district(district.id))
        }

        #expect(routeRepository.postCallCount == 0)
        #expect(routeRepository.putCallCount == 0)
        #expect(routeRepository.deleteCallCount == 0)
        #expect(pointRepository.postCallCount == 0)
        #expect(passageRepository.postCallCount == 0)
    }

    @Test
    func put_異常_ルート未登録() async {
        let route = Route.mock(id: "route-1", districtId: "district-1")
        let pack = RoutePack.mock(route: route, points: [], passages: [])
        let subject = make(
            routeRepository: .init(getHandler: { _ in nil })
        )

        await #expect(throws: Error.notFound("指定されたルートが見つかりません")) {
            _ = try await subject.put(id: route.id, pack: pack, user: .district(route.districtId))
        }
    }

    @Test
    func put_異常_URLと本文のRouteID不一致はBadRequestで保存しない() async {
        let route = Route.mock(id: "route-body", districtId: "district-1")
        let pack = RoutePack.mock(route: route, points: [], passages: [])
        let routeRepository = RouteRepositoryMock(getHandler: { _ in route })
        let pointRepository = PointRepositoryMock()
        let passageRepository = PassageRepositoryMock()
        let subject = make(
            routeRepository: routeRepository,
            pointRepository: pointRepository,
            passageRepository: passageRepository
        )

        await #expect(throws: Error.badRequest("ルートIDが一致しません")) {
            _ = try await subject.put(id: "route-url", pack: pack, user: .district(route.districtId))
        }

        #expect(routeRepository.getCallCount == 0)
        #expect(routeRepository.postCallCount == 0)
        #expect(routeRepository.putCallCount == 0)
        #expect(pointRepository.queryCallCount == 0)
        #expect(pointRepository.postCallCount == 0)
        #expect(passageRepository.queryCallCount == 0)
        #expect(passageRepository.postCallCount == 0)
    }

    @Test
    func put_正常() async throws {
        let route = Route.mock(id: "route-1", districtId: "district-1")
        var district = District.mock(id: route.districtId, festivalId: "festival-1")
        let points = [
            Point.mock(id: "p-1", routeId: route.id, index: 0, time: .init(hour: 9, minute: 0), anchor: .start),
            Point.mock(id: "p-2", routeId: route.id, index: 1, time: .init(hour: 10, minute: 0), anchor: .end)
        ]
        let pack = RoutePack.mock(route: route, points: points, passages: [])
        let routeRepository = RouteRepositoryMock(getHandler: { _ in route }, putHandler: { $0 })
        let pointRepository = PointRepositoryMock(queryHandler: { _ in [] }, postHandler: { $0 })
        let (periodRepository, editionRepository) = writeLockDependencies(for: route, district: district)
        let subject = make(
            routeRepository: routeRepository,
            periodRepository: periodRepository,
            districtRepository: .init(getHandler: { _ in district }),
            pointRepository: pointRepository,
            passageRepository: .init(queryHandler: { _ in [] }),
            editionRepository: editionRepository
        )

        let result = try await subject.put(id: route.id, pack: pack, user: .district(route.districtId))

        #expect(result.route == route)
        #expect(result.points.count == 2)
        #expect(routeRepository.getCallCount == 2)
        #expect(routeRepository.putCallCount == 1)
        #expect(routeRepository.postCallCount == 0)
        #expect(pointRepository.postCallCount == 2)
    }

    @Test("ロック取得前に移動先日程が削除された場合はRouteを保存しない")
    func put_移動先日程削除後は保存しない() async {
        let oldRoute = Route.mock(id: "route-1", districtId: "district-1", periodId: "source-period")
        let updatedRoute = Route.mock(id: oldRoute.id, districtId: oldRoute.districtId, periodId: "target-period")
        let district = District.mock(id: oldRoute.districtId, festivalId: "festival-1")
        let sourceEdition = Edition(id: "source-edition", festivalId: district.festivalId, year: 2025)
        let targetEdition = Edition(id: "target-edition", festivalId: district.festivalId, year: 2026)
        let sourcePeriod = Period.mock(id: "source-period", editionId: sourceEdition.id)
        let targetPeriod = Period.mock(id: "target-period", editionId: targetEdition.id)
        let points = [
            Point.mock(id: "start", routeId: oldRoute.id, index: 0, time: .init(hour: 9, minute: 0), anchor: .start),
            Point.mock(id: "end", routeId: oldRoute.id, index: 1, time: .init(hour: 10, minute: 0), anchor: .end)
        ]
        var targetPeriodExists = true
        let periodRepository = PeriodRepositoryMock(getHandler: { id in
            if id == sourcePeriod.id { return sourcePeriod }
            return targetPeriodExists ? targetPeriod : nil
        })
        let editionRepository = EditionRepositorySpy(
            getHandler: { id in
                id == sourceEdition.id ? sourceEdition : targetEdition
            },
            acquireWriteLockHandler: { _, _, editionId, forDeletion in
                #expect(!forDeletion)
                if editionId == targetEdition.id {
                    targetPeriodExists = false
                }
                return EditionWriteLock(editionId: editionId, token: "lock-\(editionId)")
            }
        )
        let routeRepository = RouteRepositoryMock(
            getHandler: { _ in oldRoute },
            putHandler: { $0 }
        )
        let subject = make(
            routeRepository: routeRepository,
            periodRepository: periodRepository,
            districtRepository: .init(getHandler: { _ in district }),
            editionRepository: editionRepository
        )

        await #expect(throws: Error.conflict("ルートに紐づくEditionを特定できません。")) {
            _ = try await subject.put(
                id: oldRoute.id,
                pack: .mock(route: updatedRoute, points: points, passages: []),
                user: .district(oldRoute.districtId)
            )
        }

        #expect(periodRepository.getCallCount == 4)
        #expect(routeRepository.putCallCount == 0)
        #expect(editionRepository.releasedLocks.count == 2)
    }

    @Test
    func post_異常_PointValidationErrorはBadRequest() async {
        let route = Route.mock(id: "route-1", districtId: "district-1")
        let district = District.mock(id: route.districtId, festivalId: "festival-1")
        let points = [
            Point.mock(id: "p-1", routeId: route.id, index: 0, time: .init(hour: 9, minute: 0), anchor: .start),
            Point.mock(id: "p-2", routeId: route.id, index: 1, time: .init(hour: 10, minute: 0), anchor: .start)
        ]
        let pack = RoutePack.mock(route: route, points: points, passages: [])
        let subject = make(
            districtRepository: .init(getHandler: { _ in district })
        )

        await #expect(throws: Error.badRequest("複数の出発地点が設定されています")) {
            _ = try await subject.post(districtId: route.districtId, pack: pack, user: .district(route.districtId))
        }
    }

    @Test
    func put_異常_PointValidationErrorはBadRequest() async {
        let route = Route.mock(id: "route-1", districtId: "district-1")
        let district = District.mock(id: route.districtId, festivalId: "festival-1")
        let points = [
            Point.mock(id: "p-1", routeId: route.id, index: 0, time: .init(hour: 9, minute: 0), anchor: .start),
            Point.mock(id: "p-2", routeId: route.id, index: 1, time: .init(hour: 10, minute: 0), anchor: .start)
        ]
        let pack = RoutePack.mock(route: route, points: points, passages: [])
        let subject = make(
            routeRepository: .init(getHandler: { _ in route }),
            districtRepository: .init(getHandler: { _ in district })
        )

        await #expect(throws: Error.badRequest("複数の出発地点が設定されています")) {
            _ = try await subject.put(id: route.id, pack: pack, user: .district(route.districtId))
        }
    }

    @Test
    func delete_異常_権限不一致() async {
        let route = Route.mock(id: "route-1", districtId: "district-1", periodId: "period-1")

        let subject = make(
            routeRepository: .init(getHandler: { _ in route })
        )

        await #expect(throws: Error.unauthorized("アクセス権限がありません")) {
            try await subject.delete(id: route.id, user: .district("other"))
        }
    }

    @Test
    func delete_正常() async throws {
        let route = Route.mock(id: "route-1", districtId: "district-1")
        var district = District.mock(id: route.districtId, festivalId: "festival-1")
        let routeRepository = RouteRepositoryMock(
            getHandler: { _ in route },
            deleteHandler: { _ in }
        )
        let pointRepository = PointRepositoryMock(deleteByRouteHandler: { _ in })
        let passageRepository = PassageRepositoryMock(deleteByRouteHandler: { _ in })
        let (periodRepository, editionRepository) = writeLockDependencies(for: route, district: district)

        let subject = make(
            routeRepository: routeRepository,
            periodRepository: periodRepository,
            districtRepository: .init(getHandler: { _ in district }),
            pointRepository: pointRepository,
            passageRepository: passageRepository,
            editionRepository: editionRepository
        )

        try await subject.delete(id: route.id, user: .district(route.districtId))

        #expect(routeRepository.deleteCallCount == 1)
        #expect(pointRepository.deleteByRouteCallCount == 1)
        #expect(passageRepository.deleteByRouteCallCount == 1)
    }

    @Test
    func post_異常_本部編集中で更新禁止() async {
        let route = Route.mock(id: "route-1", districtId: "district-1")
        let district = District.mock(id: route.districtId, festivalId: "festival-1")
        let festival = Festival.mock(id: district.festivalId, subname: "祭本部")
        let pack = RoutePack.mock(route: route, points: [], passages: [])
        let subject = make(
            districtRepository: .init(getHandler: { _ in
                var item = district
                item.isEditable = false
                return item
            }),
            festivalRepository: .init(getHandler: { _ in festival })
        )

        await #expect(throws: Error.forbidden("祭本部がルートの更新を停止しています。")) {
            _ = try await subject.post(districtId: route.districtId, pack: pack, user: .district(route.districtId))
        }
    }

    @Test
    func put_異常_本部編集中で更新禁止() async {
        let route = Route.mock(id: "route-1", districtId: "district-1")
        let district = District.mock(id: route.districtId, festivalId: "festival-1")
        let festival = Festival.mock(id: district.festivalId, subname: "祭本部")
        let pack = RoutePack.mock(route: route, points: [], passages: [])
        let subject = make(
            routeRepository: .init(getHandler: { _ in route }),
            districtRepository: .init(getHandler: { _ in
                var item = district
                item.isEditable = false
                return item
            }),
            festivalRepository: .init(getHandler: { _ in festival })
        )

        await #expect(throws: Error.forbidden("祭本部がルートの更新を停止しています。")) {
            _ = try await subject.put(id: route.id, pack: pack, user: .district(route.districtId))
        }
    }

    @Test
    func delete_異常_本部編集中で更新禁止() async {
        let route = Route.mock(id: "route-1", districtId: "district-1")
        let district = District.mock(id: route.districtId, festivalId: "festival-1")
        let festival = Festival.mock(id: district.festivalId, subname: "祭本部")
        let subject = make(
            routeRepository: .init(getHandler: { _ in route }),
            districtRepository: .init(getHandler: { _ in
                var item = district
                item.isEditable = false
                return item
            }),
            festivalRepository: .init(getHandler: { _ in festival })
        )

        await #expect(throws: Error.forbidden("祭本部がルートの更新を停止しています。")) {
            try await subject.delete(id: route.id, user: .district(route.districtId))
        }
    }

    @Test
    func query_異常_依存エラーを透過() async {
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let subject = make(
            routeRepository: .init(queryHandler: { _ in throw TestError.intentional }),
            districtRepository: .init(getHandler: { _ in district })
        )

        await #expect(throws: TestError.intentional) {
            _ = try await subject.query(
                by: "district-1",
                type: .all,
                now: .init(year: 2026, month: 2, day: 22),
                user: .guest
            )
        }
    }
}

private extension RouteUsecaseTest {
    func make(
        routeRepository: RouteRepositoryMock = .init(),
        periodRepository: PeriodRepositoryMock = .init(),
        districtRepository: DistrictRepositoryMock = .init(),
        festivalRepository: FestivalRepositoryMock = .init(),
        pointRepository: PointRepositoryMock = .init(),
        passageRepository: PassageRepositoryMock = .init(),
        activeEditionRepository: ActiveEditionRepositoryProtocol = ActiveEditionRepositorySpy(),
        editionRepository: EditionRepositoryProtocol = EditionRepositorySpy()
    ) -> RouteUsecase {
        withDependencies {
            $0[RouteRepositoryKey.self] = routeRepository
            $0[PeriodRepositoryKey.self] = periodRepository
            $0[DistrictRepositoryKey.self] = districtRepository
            $0[FestivalRepositoryKey.self] = festivalRepository
            $0[PointRepositoryKey.self] = pointRepository
            $0[PassageRepositoryKey.self] = passageRepository
            $0[ActiveEditionRepositoryKey.self] = activeEditionRepository
            $0[EditionRepositoryKey.self] = editionRepository
        } operation: {
            RouteUsecase()
        }
    }

    private func writeLockDependencies(for route: Route, district: District) -> (
        periodRepository: PeriodRepositoryMock,
        editionRepository: EditionRepositorySpy
    ) {
        let edition = Edition(id: "edition-1", festivalId: district.festivalId, year: 2026)
        let period = Period.mock(id: route.periodId, editionId: edition.id)
        return (
            PeriodRepositoryMock(getHandler: { _ in period }),
            EditionRepositorySpy(getHandler: { _ in edition })
        )
    }
}
