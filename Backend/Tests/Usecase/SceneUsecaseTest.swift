import Dependencies
import Foundation
import Shared
import Testing
@testable import Backend

struct SceneUsecaseTest {
    @Test
    func fetchLaunchFestivalPack_正常_有効Edition未設定なら基本情報のみ返す() async throws {
        let now = makeDate(year: 2026, month: 2, day: 22, hour: 12)
        let festival = Festival.mock(id: "festival-1")
        let activeDistrict = District.mock(id: "district-1", festivalId: festival.id)
        var inactiveDistrict = District.mock(id: "district-2", festivalId: festival.id)
        inactiveDistrict.isActive = false
        let districts = [activeDistrict, inactiveDistrict]

        let festivalRepository = FestivalRepositoryMock(getHandler: { _ in festival })
        let districtRepository = DistrictRepositoryMock(queryHandler: { _ in districts })
        let subject = make(
            festivalRepository: festivalRepository,
            districtRepository: districtRepository,
            periodRepository: .init(queryByYearHandler: { _, _ in [] })
        )

        let result = try await subject.fetchLaunchFestivalPack(festivalId: festival.id, user: .guest, now: now)

        #expect(result.festival == festival)
        #expect(result.edition == nil)
        #expect(result.periods.isEmpty)
        #expect(result.districts == [activeDistrict])
        #expect(result.isLoginAllowed)
        #expect(result.locations.isEmpty)
        #expect(result.checkpoints.isEmpty)
        #expect(result.hazardSections.isEmpty)
        #expect(festivalRepository.getCallCount == 1)
        #expect(districtRepository.queryCallCount == 1)
    }

    @Test
    func fetchLaunchFestivalPack_正常_本部権限は全情報取得() async throws {
        let now = makeDate(year: 2026, month: 2, day: 22, hour: 12)
        let festival = Festival.mock(id: "festival-1")
        let activeDistrict = District.mock(id: "district-1", festivalId: festival.id)
        var inactiveDistrict = District.mock(id: "district-2", festivalId: festival.id)
        inactiveDistrict.isActive = false
        let districts = [activeDistrict, inactiveDistrict]
        let edition = Edition(id: "edition-2026", festivalId: festival.id, year: 2026)
        let period = Period.mock(
            id: "period-1", editionId: edition.id, date: .from(now), start: .init(hour: 9, minute: 0),
            end: .init(hour: 13, minute: 0))
        let location = FloatLocation.mock(id: "loc-1", districtId: "district-1")
        let checkpoint = Checkpoint.mock(id: "cp-1", festivalId: festival.id)
        let hazard = HazardSection.mock(id: "hz-1", festivalId: festival.id)

        let festivalRepository = FestivalRepositoryMock(getHandler: { _ in festival })
        let districtRepository = DistrictRepositoryMock(queryHandler: { _ in districts })
        let subject = make(
            festivalRepository: festivalRepository,
            districtRepository: districtRepository,
            activeEditionRepository: .init(getHandler: { _ in
                ActiveEdition(festivalId: festival.id, editionId: edition.id)
            }),
            editionRepository: .init(getHandler: { _ in edition }),
            periodRepository: .init(queryByEditionHandler: { editionId in editionId == edition.id ? [period] : [] }),
            locationRepository: .init(queryHandler: { _ in [location] }),
            checkpointRepository: .init(queryHandler: { _ in [checkpoint] }),
            hazardRepository: .init(queryHandler: { _ in [hazard] })
        )

        let result = try await subject.fetchLaunchFestivalPack(
            festivalId: festival.id, user: .headquarter(festival.id), now: now)

        #expect(result.edition == edition)
        #expect(result.periods == [period])
        #expect(result.locations == [location])
        #expect(result.checkpoints == [checkpoint])
        #expect(result.hazardSections == [hazard])
        #expect(result.districts == [activeDistrict])
        #expect(result.isLoginAllowed)
        #expect(festivalRepository.getCallCount == 1)
        #expect(districtRepository.queryCallCount == 1)
    }

    @Test
    func fetchLaunchFestivalPack_正常_現在年に関係なく有効Editionの期間を返す() async throws {
        let now = makeDate(year: 2026, month: 2, day: 22, hour: 12)
        let festival = Festival.mock(id: "festival-1")
        let edition = Edition(id: "edition-2028", festivalId: festival.id, year: 2028)
        let activePeriod = Period.mock(id: "active", editionId: edition.id, date: .init(year: 2028, month: 2, day: 22))
        let periodRepository = PeriodRepositoryMock(queryByEditionHandler: { editionId in
            #expect(editionId == edition.id)
            return [activePeriod]
        })
        let subject = make(
            festivalRepository: .init(getHandler: { _ in festival }),
            districtRepository: .init(queryHandler: { _ in [] }),
            activeEditionRepository: .init(getHandler: { _ in
                ActiveEdition(festivalId: festival.id, editionId: edition.id)
            }),
            editionRepository: .init(getHandler: { _ in edition }),
            periodRepository: periodRepository,
            locationRepository: .init(queryHandler: { _ in [] })
        )

        let result = try await subject.fetchLaunchFestivalPack(festivalId: festival.id, user: .guest, now: now)

        #expect(result.edition == edition)
        #expect(result.periods == [activePeriod])
        #expect(periodRepository.queryByEditionCallCount == 1)
    }

    @Test
    func fetchLaunchFestivalPack_正常_有効Editionの期間が空でもEditionを維持する() async throws {
        let now = makeDate(year: 2026, month: 2, day: 22, hour: 12)
        let festival = Festival.mock(id: "festival-1")
        let edition = Edition(id: "edition-2025", festivalId: festival.id, year: 2025)
        let subject = make(
            festivalRepository: .init(getHandler: { _ in festival }),
            districtRepository: .init(queryHandler: { _ in [] }),
            activeEditionRepository: .init(getHandler: { _ in
                ActiveEdition(festivalId: festival.id, editionId: edition.id)
            }),
            editionRepository: .init(getHandler: { _ in edition }),
            periodRepository: .init(queryByEditionHandler: { _ in [] })
        )

        let result = try await subject.fetchLaunchFestivalPack(festivalId: festival.id, user: .guest, now: now)

        #expect(result.edition == edition)
        #expect(result.periods.isEmpty)
    }

    @Test
    func fetchLaunchFestivalPack_正常_他祭典の本部権限は公開情報へフォールバック() async throws {
        let festival = Festival.mock(id: "festival-target")
        let districts = [District.mock(id: "district-target", festivalId: festival.id)]
        let checkpointRepository = CheckpointRepositoryMock(queryHandler: { _ in
            [.mock(id: "private-checkpoint", festivalId: festival.id)]
        })
        let hazardRepository = HazardSectionRepositoryMock(queryHandler: { _ in
            [.mock(id: "private-hazard", festivalId: festival.id)]
        })
        let districtRepository = DistrictRepositoryMock(queryHandler: { _ in districts })
        let subject = make(
            festivalRepository: .init(getHandler: { _ in festival }),
            districtRepository: districtRepository,
            periodRepository: .init(queryByYearHandler: { _, _ in [] }),
            checkpointRepository: checkpointRepository,
            hazardRepository: hazardRepository
        )

        let result = try await subject.fetchLaunchFestivalPack(
            festivalId: festival.id,
            user: .headquarter("festival-other"),
            now: makeDate(year: 2026, month: 2, day: 22, hour: 12)
        )

        #expect(result.festival == festival)
        #expect(result.districts == districts)
        #expect(result.checkpoints.isEmpty)
        #expect(result.hazardSections.isEmpty)
        #expect(checkpointRepository.queryCallCount == 0)
        #expect(hazardRepository.queryCallCount == 0)
    }

    @Test
    func fetchLaunchFestivalPack_正常_所属外の地区権限は公開情報へフォールバック() async throws {
        let festival = Festival.mock(id: "festival-target")
        let otherDistrict = District.mock(id: "district-other", festivalId: "festival-other")
        let districtRepository = DistrictRepositoryMock(
            getHandler: { _ in otherDistrict },
            queryHandler: { _ in [] }
        )
        let checkpointRepository = CheckpointRepositoryMock(queryHandler: { _ in
            [.mock(id: "private-checkpoint", festivalId: festival.id)]
        })
        let hazardRepository = HazardSectionRepositoryMock(queryHandler: { _ in
            [.mock(id: "private-hazard", festivalId: festival.id)]
        })
        let subject = make(
            festivalRepository: .init(getHandler: { _ in festival }),
            districtRepository: districtRepository,
            periodRepository: .init(queryByYearHandler: { _, _ in [] }),
            checkpointRepository: checkpointRepository,
            hazardRepository: hazardRepository
        )

        let result = try await subject.fetchLaunchFestivalPack(
            festivalId: festival.id,
            user: .district("district-other"),
            now: makeDate(year: 2026, month: 2, day: 22, hour: 12)
        )

        #expect(result.festival == festival)
        #expect(result.districts.isEmpty)
        #expect(result.checkpoints.isEmpty)
        #expect(result.hazardSections.isEmpty)
        #expect(result.isLoginAllowed)
        #expect(districtRepository.getCallCount == 1)
        #expect(districtRepository.queryCallCount == 1)
        #expect(checkpointRepository.queryCallCount == 0)
        #expect(hazardRepository.queryCallCount == 0)
    }

    @Test
    func fetchLaunchFestivalPack_異常_地区一覧取得エラーは伝播() async {
        let districtRepository = DistrictRepositoryMock(queryHandler: { _ in
            throw TestError.intentional
        })
        let subject = make(districtRepository: districtRepository)

        await #expect(throws: TestError.intentional) {
            _ = try await subject.fetchLaunchFestivalPack(
                festivalId: "festival-target",
                user: .district("district-user"),
                now: .now
            )
        }

        #expect(districtRepository.queryCallCount == 1)
    }

    @Test
    func fetchLaunchFestivalPack_正常_所属祭典の地区権限を許可() async throws {
        let now = makeDate(year: 2026, month: 2, day: 22, hour: 12)
        let festival = Festival.mock(id: "festival-1")
        let district = District.mock(id: "district-1", festivalId: festival.id)
        let districtRepository = DistrictRepositoryMock(queryHandler: { _ in [district] })
        let subject = make(
            festivalRepository: .init(getHandler: { _ in festival }),
            districtRepository: districtRepository,
            periodRepository: .init(queryByYearHandler: { _, _ in [] }),
            locationRepository: .init(getHandler: { _, _ in nil }),
            checkpointRepository: .init(queryHandler: { _ in [] }),
            hazardRepository: .init(queryHandler: { _ in [] })
        )

        let result = try await subject.fetchLaunchFestivalPack(
            festivalId: festival.id,
            user: .district(district.id),
            now: now
        )

        #expect(result.festival == festival)
        #expect(result.districts == [district])
        #expect(result.isLoginAllowed)
        #expect(result.checkpoints.isEmpty)
        #expect(result.hazardSections.isEmpty)
        #expect(districtRepository.getCallCount == 0)
        #expect(districtRepository.queryCallCount == 1)
    }

    @Test
    func fetchLaunchFestivalPack_正常_非参加地区管理者は公開Packとログイン不可を返す() async throws {
        let festival = Festival.mock(id: "festival-1")
        var userDistrict = District.mock(id: "district-user", festivalId: festival.id)
        userDistrict.isActive = false
        let activeDistrict = District.mock(id: "district-active", festivalId: festival.id)
        let districtRepository = DistrictRepositoryMock(queryHandler: { _ in [userDistrict, activeDistrict] })
        let checkpointRepository = CheckpointRepositoryMock(queryHandler: { _ in
            Issue.record("non-participating district should receive the public pack")
            return []
        })
        let subject = make(
            festivalRepository: .init(getHandler: { _ in festival }),
            districtRepository: districtRepository,
            checkpointRepository: checkpointRepository
        )

        let result = try await subject.fetchLaunchFestivalPack(
            festivalId: festival.id,
            user: .district(userDistrict.id),
            now: makeDate(year: 2026, month: 2, day: 22, hour: 12)
        )

        #expect(result.districts == [activeDistrict])
        #expect(!result.isLoginAllowed)
        #expect(result.checkpoints.isEmpty)
        #expect(districtRepository.getCallCount == 0)
        #expect(districtRepository.queryCallCount == 1)
        #expect(checkpointRepository.queryCallCount == 0)
    }

    @Test
    func fetchLaunchFestivalPack_正常_所属地区が見つからない町管理者はログイン不可() async throws {
        let festival = Festival.mock(id: "festival-1")
        let districtRepository = DistrictRepositoryMock(
            getHandler: { _ in nil },
            queryHandler: { _ in [] }
        )
        let subject = make(
            festivalRepository: .init(getHandler: { _ in festival }),
            districtRepository: districtRepository
        )

        let result = try await subject.fetchLaunchFestivalPack(
            festivalId: festival.id,
            user: .district("district-missing"),
            now: makeDate(year: 2026, month: 2, day: 22, hour: 12)
        )

        #expect(result.districts.isEmpty)
        #expect(!result.isLoginAllowed)
        #expect(districtRepository.queryCallCount == 1)
        #expect(districtRepository.getCallCount == 1)
    }

    @Test
    func fetchLaunchFestivalPack_異常_地区未登録() async {
        let subject = make(
            districtRepository: .init(getHandler: { _ in nil })
        )

        await #expect(throws: Error.notFound("District district-missing が見つかりません")) {
            _ = try await subject.fetchLaunchFestivalPack(districtId: "district-missing", user: .guest, now: .now)
        }
    }

    @Test
    func fetchLaunchPack_正常_FestivalとDistrictは同じ有効Editionを返す() async throws {
        let now = makeDate(year: 2026, month: 2, day: 22, hour: 12)
        let festival = Festival.mock(id: "festival-1")
        let district = District.mock(id: "district-1", festivalId: festival.id)
        let edition = Edition(id: "edition-2024", festivalId: festival.id, year: 2024)
        let period = Period.mock(
            id: "period-2024",
            editionId: edition.id,
            date: .init(year: 2024, month: 2, day: 22),
            start: .init(hour: 11, minute: 0),
            end: .init(hour: 13, minute: 0)
        )
        let activeRoute = Route.mock(id: "route-2024", districtId: district.id, periodId: period.id)
        let otherEditionRoute = Route.mock(id: "route-2026", districtId: district.id, periodId: "period-2026")
        let routeRepository = RouteRepositoryMock(queryByEditionHandler: { _, editionId in
            #expect(editionId == edition.id)
            return [activeRoute]
        })
        let subject = make(
            festivalRepository: .init(getHandler: { _ in festival }),
            districtRepository: .init(
                getHandler: { _ in district },
                queryHandler: { _ in [district] }
            ),
            activeEditionRepository: .init(getHandler: { _ in
                ActiveEdition(festivalId: festival.id, editionId: edition.id)
            }),
            editionRepository: .init(getHandler: { _ in edition }),
            periodRepository: .init(queryByEditionHandler: { editionId in
                #expect(editionId == edition.id)
                return [period]
            }),
            performanceRepository: .init(queryHandler: { _ in [] }),
            routeRepository: routeRepository,
            pointRepository: .init(queryHandler: { _ in [] }),
            passageRepository: .init(queryHandler: { _ in [] })
        )

        let festivalPack = try await subject.fetchLaunchFestivalPack(festivalId: festival.id, user: .guest, now: now)
        let districtPack = try await subject.fetchLaunchDistrictPack(districtId: district.id, user: .guest, now: now)

        #expect(festivalPack.edition == edition)
        #expect(festivalPack.periods == [period])
        #expect(districtPack.editionId == festivalPack.edition?.id)
        #expect(districtPack.routes == [activeRoute])
        #expect(!districtPack.routes.contains(otherEditionRoute))
        #expect(routeRepository.queryByEditionCallCount == 1)
    }

    @Test
    func fetchLaunchDistrictPack_正常_有効Edition未設定ならPerformanceだけ維持する() async throws {
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let performance = Performance.mock(id: "performance-1", districtId: district.id)
        let routeRepository = RouteRepositoryMock()
        let periodRepository = PeriodRepositoryMock()
        let subject = make(
            districtRepository: .init(getHandler: { _ in district }),
            periodRepository: periodRepository,
            performanceRepository: .init(queryHandler: { _ in [performance] }),
            routeRepository: routeRepository
        )

        let result = try await subject.fetchLaunchDistrictPack(districtId: district.id, user: .guest, now: .now)

        #expect(result.editionId == nil)
        #expect(result.performances == [performance])
        #expect(result.routes.isEmpty)
        #expect(result.points.isEmpty)
        #expect(result.passages.isEmpty)
        #expect(result.currentRouteId == nil)
        #expect(periodRepository.queryByEditionCallCount == 0)
        #expect(routeRepository.queryByEditionCallCount == 0)
    }

    @Test
    func fetchLaunchDistrictPack_正常_有効EditionのPeriodが空ならRouteも空でEditionを維持する() async throws {
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let edition = Edition(id: "edition-2025", festivalId: district.festivalId, year: 2025)
        let periodRepository = PeriodRepositoryMock(queryByEditionHandler: { editionId in
            #expect(editionId == edition.id)
            return []
        })
        let routeRepository = RouteRepositoryMock(queryByEditionHandler: { _, editionId in
            #expect(editionId == edition.id)
            return []
        })
        let subject = make(
            districtRepository: .init(getHandler: { _ in district }),
            activeEditionRepository: .init(getHandler: { _ in
                ActiveEdition(festivalId: district.festivalId, editionId: edition.id)
            }),
            editionRepository: .init(getHandler: { _ in edition }),
            periodRepository: periodRepository,
            performanceRepository: .init(queryHandler: { _ in [] }),
            routeRepository: routeRepository
        )

        let result = try await subject.fetchLaunchDistrictPack(
            districtId: district.id,
            user: .guest,
            now: makeDate(year: 2026, month: 2, day: 22, hour: 12)
        )

        #expect(result.editionId == edition.id)
        #expect(result.routes.isEmpty)
        #expect(result.points.isEmpty)
        #expect(result.passages.isEmpty)
        #expect(result.currentRouteId == nil)
        #expect(periodRepository.queryByEditionCallCount == 1)
        #expect(routeRepository.queryByEditionCallCount == 1)
    }

    @Test
    func fetchLaunchDistrictPack_正常_地区権限は非公開ルート取得() async throws {
        let now = makeDate(year: 2026, month: 2, day: 22, hour: 12)
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let edition = Edition(id: "edition-2027", festivalId: district.festivalId, year: 2027)
        let activePeriod = Period.mock(
            id: "period-next",
            editionId: edition.id,
            date: .init(year: 2027, month: 2, day: 22),
            start: .init(hour: 11, minute: 0),
            end: .init(hour: 13, minute: 0)
        )
        let route = Route.mock(id: "route-1", districtId: district.id, periodId: activePeriod.id, visibility: .admin)
        let point = Point.mock(id: "point-1", routeId: route.id)
        let passage = RoutePassage.mock(id: "passage-1", routeId: route.id, districtId: district.id)

        let routeRepository = RouteRepositoryMock(queryByEditionHandler: { _, editionId in
            #expect(editionId == edition.id)
            return [route]
        })
        let pointRepository = PointRepositoryMock(queryHandler: { _ in [point] })
        let passageRepository = PassageRepositoryMock(queryHandler: { _ in [passage] })

        let subject = make(
            districtRepository: .init(getHandler: { _ in district }),
            activeEditionRepository: .init(getHandler: { _ in
                ActiveEdition(festivalId: district.festivalId, editionId: edition.id)
            }),
            editionRepository: .init(getHandler: { _ in edition }),
            periodRepository: .init(queryByEditionHandler: { editionId in editionId == edition.id ? [activePeriod] : []
            }),
            performanceRepository: .init(queryHandler: { _ in [] }),
            routeRepository: routeRepository,
            pointRepository: pointRepository,
            passageRepository: passageRepository
        )

        let result = try await subject.fetchLaunchDistrictPack(
            districtId: district.id, user: .district(district.id), now: now)

        #expect(result.editionId == edition.id)
        #expect(result.routes == [route])
        #expect(result.currentRouteId == route.id)
        #expect(result.points == [point])
        #expect(result.passages == [passage])
        #expect(routeRepository.queryByEditionCallCount == 1)
    }

    @Test
    func fetchLaunchDistrictPack_正常_過去Editionへ切り戻したRouteを返す() async throws {
        let now = makeDate(year: 2026, month: 2, day: 22, hour: 12)
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let edition = Edition(id: "edition-2024", festivalId: district.festivalId, year: 2024)
        let previousPeriod = Period.mock(
            id: "period-previous",
            editionId: edition.id,
            date: .init(year: 2024, month: 2, day: 22),
            start: .init(hour: 11, minute: 0),
            end: .init(hour: 13, minute: 0)
        )
        let route = Route.mock(id: "route-previous", districtId: district.id, periodId: previousPeriod.id)
        let routeRepository = RouteRepositoryMock(queryByEditionHandler: { _, editionId in
            #expect(editionId == edition.id)
            return [route]
        })

        let subject = make(
            districtRepository: .init(getHandler: { _ in district }),
            activeEditionRepository: .init(getHandler: { _ in
                ActiveEdition(festivalId: district.festivalId, editionId: edition.id)
            }),
            editionRepository: .init(getHandler: { _ in edition }),
            periodRepository: .init(queryByEditionHandler: { _ in [previousPeriod] }),
            performanceRepository: .init(queryHandler: { _ in [] }),
            routeRepository: routeRepository,
            pointRepository: .init(queryHandler: { _ in [] }),
            passageRepository: .init(queryHandler: { _ in [] })
        )

        let result = try await subject.fetchLaunchDistrictPack(
            districtId: district.id,
            user: .guest,
            now: now
        )

        #expect(result.editionId == edition.id)
        #expect(result.routes == [route])
        #expect(result.currentRouteId == route.id)
    }

    @Test
    func fetchLaunchDistrictPack_正常_ゲストは非公開ルート除外() async throws {
        let now = makeDate(year: 2026, month: 2, day: 22, hour: 12)
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let edition = Edition(id: "edition-2026", festivalId: district.festivalId, year: 2026)
        let period = Period.mock(
            id: "period-1", editionId: edition.id, date: .from(now), start: .init(hour: 11, minute: 0),
            end: .init(hour: 13, minute: 0))
        let adminRoute = Route.mock(id: "route-1", districtId: district.id, periodId: period.id, visibility: .admin)
        let routeRepository = RouteRepositoryMock(queryByEditionHandler: { _, _ in [adminRoute] })
        let pointRepository = PointRepositoryMock(queryHandler: { _ in
            Issue.record("points should not be queried when route is filtered")
            return []
        })
        let passageRepository = PassageRepositoryMock(queryHandler: { _ in
            Issue.record("passages should not be queried when route is filtered")
            return []
        })

        let subject = make(
            districtRepository: .init(getHandler: { _ in district }),
            activeEditionRepository: .init(getHandler: { _ in
                ActiveEdition(festivalId: district.festivalId, editionId: edition.id)
            }),
            editionRepository: .init(getHandler: { _ in edition }),
            periodRepository: .init(queryByEditionHandler: { _ in [period] }),
            performanceRepository: .init(queryHandler: { _ in [] }),
            routeRepository: routeRepository,
            pointRepository: pointRepository,
            passageRepository: passageRepository
        )

        let result = try await subject.fetchLaunchDistrictPack(districtId: district.id, user: .guest, now: now)

        #expect(result.routes.isEmpty)
        #expect(result.currentRouteId == nil)
        #expect(result.points.isEmpty)
        #expect(result.passages.isEmpty)
        #expect(result.performances.isEmpty)
        #expect(routeRepository.queryByEditionCallCount == 1)
        #expect(pointRepository.queryCallCount == 0)
        #expect(passageRepository.queryCallCount == 0)
    }

    @Test("非参加町の町管理者はGuest相当のルート取得範囲になる")
    func fetchLaunchDistrictPack_非参加町はGuest相当() async throws {
        let now = makeDate(year: 2026, month: 2, day: 22, hour: 12)
        var district = District.mock(id: "district-1", festivalId: "festival-1")
        district.isActive = false
        let edition = Edition(id: "edition-2026", festivalId: district.festivalId, year: 2026)
        let period = Period.mock(
            id: "period-1", editionId: edition.id, date: .from(now), start: .init(hour: 11, minute: 0),
            end: .init(hour: 13, minute: 0))
        let adminRoute = Route.mock(id: "admin-route", districtId: district.id, periodId: period.id, visibility: .admin)
        let publicRoute = Route.mock(
            id: "public-route", districtId: district.id, periodId: period.id, visibility: .route)
        let point = Point.mock(id: "point-1", routeId: publicRoute.id, time: .init(hour: 12, minute: 34))
        let subject = make(
            districtRepository: .init(getHandler: { _ in district }),
            activeEditionRepository: .init(getHandler: { _ in
                ActiveEdition(festivalId: district.festivalId, editionId: edition.id)
            }),
            editionRepository: .init(getHandler: { _ in edition }),
            periodRepository: .init(queryByEditionHandler: { _ in [period] }),
            performanceRepository: .init(queryHandler: { _ in [] }),
            routeRepository: .init(queryByEditionHandler: { _, _ in [adminRoute, publicRoute] }),
            pointRepository: .init(queryHandler: { _ in [point] }),
            passageRepository: .init(queryHandler: { _ in [] })
        )

        let result = try await subject.fetchLaunchDistrictPack(
            districtId: district.id,
            user: .district(district.id),
            now: now
        )

        #expect(result.routes == [publicRoute])
        #expect(result.currentRouteId == publicRoute.id)
        #expect(result.points.first?.time == nil)
    }

    @Test
    func fetchLaunchDistrictPack_正常_visibilityRouteで対象外ユーザーの時刻をマスク() async throws {
        let now = makeDate(year: 2026, month: 2, day: 22, hour: 12)
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let edition = Edition(id: "edition-2026", festivalId: district.festivalId, year: 2026)
        let period = Period.mock(
            id: "period-1", editionId: edition.id, date: .from(now), start: .init(hour: 11, minute: 0),
            end: .init(hour: 13, minute: 0))
        let route = Route.mock(id: "route-1", districtId: district.id, periodId: period.id, visibility: .route)
        let point = Point.mock(id: "point-1", routeId: route.id, time: .init(hour: 12, minute: 34))

        let subject = make(
            districtRepository: .init(getHandler: { _ in district }),
            activeEditionRepository: .init(getHandler: { _ in
                ActiveEdition(festivalId: district.festivalId, editionId: edition.id)
            }),
            editionRepository: .init(getHandler: { _ in edition }),
            periodRepository: .init(queryByEditionHandler: { _ in [period] }),
            performanceRepository: .init(queryHandler: { _ in [] }),
            routeRepository: .init(queryByEditionHandler: { _, _ in [route] }),
            pointRepository: .init(queryHandler: { _ in [point] }),
            passageRepository: .init(queryHandler: { _ in [] })
        )

        let result = try await subject.fetchLaunchDistrictPack(districtId: district.id, user: .guest, now: now)

        #expect(result.routes == [route])
        #expect(result.currentRouteId == route.id)
        #expect(result.points.count == 1)
        #expect(result.points[0].time == nil)
    }

    @Test
    func fetchLaunchDistrictPack_正常_periodId指定時は一致Routeを優先する() async throws {
        let now = makeDate(year: 2026, month: 2, day: 22, hour: 12)
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let edition = Edition(id: "edition-2026", festivalId: district.festivalId, year: 2026)
        let nearestPeriod = Period.mock(
            id: "period-nearest", editionId: edition.id, date: .init(year: 2026, month: 2, day: 22),
            start: .init(hour: 11, minute: 0), end: .init(hour: 13, minute: 0))
        let requestedPeriod = Period.mock(
            id: "period-requested", editionId: edition.id, date: .init(year: 2026, month: 2, day: 25),
            start: .init(hour: 11, minute: 0), end: .init(hour: 13, minute: 0))
        let nearestRoute = Route.mock(
            id: "route-nearest", districtId: district.id, periodId: nearestPeriod.id, visibility: .all)
        let requestedRoute = Route.mock(
            id: "route-requested", districtId: district.id, periodId: requestedPeriod.id, visibility: .all)
        let requestedPoint = Point.mock(id: "point-requested", routeId: requestedRoute.id)
        let requestedPassage = RoutePassage.mock(
            id: "passage-requested", routeId: requestedRoute.id, districtId: district.id)

        let subject = make(
            districtRepository: .init(getHandler: { _ in district }),
            activeEditionRepository: .init(getHandler: { _ in
                ActiveEdition(festivalId: district.festivalId, editionId: edition.id)
            }),
            editionRepository: .init(getHandler: { _ in edition }),
            periodRepository: .init(queryByEditionHandler: { _ in [nearestPeriod, requestedPeriod] }),
            performanceRepository: .init(queryHandler: { _ in [] }),
            routeRepository: .init(queryByEditionHandler: { _, _ in [nearestRoute, requestedRoute] }),
            pointRepository: .init(queryHandler: { routeId in
                routeId == requestedRoute.id ? [requestedPoint] : []
            }),
            passageRepository: .init(queryHandler: { routeId in
                routeId == requestedRoute.id ? [requestedPassage] : []
            })
        )

        let result = try await subject.fetchLaunchDistrictPack(
            districtId: district.id,
            user: .guest,
            now: now,
            periodId: requestedPeriod.id
        )

        #expect(result.currentRouteId == requestedRoute.id)
        #expect(result.points == [requestedPoint])
        #expect(result.passages == [requestedPassage])
    }

    @Test
    func fetchLaunchDistrictPack_正常_periodId未一致なら従来選定へフォールバック() async throws {
        let now = makeDate(year: 2026, month: 2, day: 22, hour: 12)
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let edition = Edition(id: "edition-2026", festivalId: district.festivalId, year: 2026)
        let nearestPeriod = Period.mock(
            id: "period-nearest", editionId: edition.id, date: .init(year: 2026, month: 2, day: 22),
            start: .init(hour: 11, minute: 0), end: .init(hour: 13, minute: 0))
        let otherPeriod = Period.mock(
            id: "period-other", editionId: edition.id, date: .init(year: 2026, month: 2, day: 25),
            start: .init(hour: 11, minute: 0), end: .init(hour: 13, minute: 0))
        let nearestRoute = Route.mock(
            id: "route-nearest", districtId: district.id, periodId: nearestPeriod.id, visibility: .all)
        let otherRoute = Route.mock(
            id: "route-other", districtId: district.id, periodId: otherPeriod.id, visibility: .all)
        let nearestPoint = Point.mock(id: "point-nearest", routeId: nearestRoute.id)

        let subject = make(
            districtRepository: .init(getHandler: { _ in district }),
            activeEditionRepository: .init(getHandler: { _ in
                ActiveEdition(festivalId: district.festivalId, editionId: edition.id)
            }),
            editionRepository: .init(getHandler: { _ in edition }),
            periodRepository: .init(queryByEditionHandler: { _ in [nearestPeriod, otherPeriod] }),
            performanceRepository: .init(queryHandler: { _ in [] }),
            routeRepository: .init(queryByEditionHandler: { _, _ in [nearestRoute, otherRoute] }),
            pointRepository: .init(queryHandler: { routeId in
                routeId == nearestRoute.id ? [nearestPoint] : []
            }),
            passageRepository: .init(queryHandler: { _ in [] })
        )

        let result = try await subject.fetchLaunchDistrictPack(
            districtId: district.id,
            user: .guest,
            now: now,
            periodId: "period-not-found"
        )

        #expect(result.currentRouteId == nearestRoute.id)
        #expect(result.points == [nearestPoint])
    }

    @Test
    func fetchLaunchDistrictPack_異常_依存エラーを透過() async {
        let subject = make(
            districtRepository: .init(getHandler: { _ in .mock(id: "district-1", festivalId: "festival-1") }),
            activeEditionRepository: .init(getHandler: { _ in
                ActiveEdition(festivalId: "festival-1", editionId: "edition-2026")
            }),
            editionRepository: .init(getHandler: { _ in .init(id: "edition-2026", festivalId: "festival-1", year: 2026)
            }),
            periodRepository: .init(queryByEditionHandler: { _ in [.mock(editionId: "edition-2026")] }),
            routeRepository: .init(queryByEditionHandler: { _, _ in throw TestError.intentional })
        )

        await #expect(throws: TestError.intentional) {
            _ = try await subject.fetchLaunchDistrictPack(
                districtId: "district-1",
                user: .district("district-1"),
                now: makeDate(year: 2026, month: 2, day: 22, hour: 12)
            )
        }
    }
}

private extension SceneUsecaseTest {
    func make(
        festivalRepository: FestivalRepositoryMock = .init(),
        districtRepository: DistrictRepositoryMock = .init(),
        activeEditionRepository: ActiveEditionRepositorySpy = .init(),
        editionRepository: EditionRepositorySpy = .init(),
        periodRepository: PeriodRepositoryMock = .init(),
        locationRepository: LocationRepositoryMock = .init(),
        checkpointRepository: CheckpointRepositoryMock = .init(),
        hazardRepository: HazardSectionRepositoryMock = .init(),
        performanceRepository: PerformanceRepositoryMock = .init(),
        routeRepository: RouteRepositoryMock = .init(),
        pointRepository: PointRepositoryMock = .init(),
        passageRepository: PassageRepositoryMock = .init()
    ) -> SceneUsecase {
        withDependencies {
            $0[FestivalRepositoryKey.self] = festivalRepository
            $0[DistrictRepositoryKey.self] = districtRepository
            $0[ActiveEditionRepositoryKey.self] = activeEditionRepository
            $0[EditionRepositoryKey.self] = editionRepository
            $0[PeriodRepositoryKey.self] = periodRepository
            $0[LocationRepositoryKey.self] = locationRepository
            $0[CheckpointRepositoryKey.self] = checkpointRepository
            $0[HazardSectionRepositoryKey.self] = hazardRepository
            $0[PerformanceRepositoryKey.self] = performanceRepository
            $0[RouteRepositoryKey.self] = routeRepository
            $0[PointRepositoryKey.self] = pointRepository
            $0[PassageRepositoryKey.self] = passageRepository
        } operation: {
            SceneUsecase()
        }
    }
}
