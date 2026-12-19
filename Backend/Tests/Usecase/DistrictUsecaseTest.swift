import Foundation
import Dependencies
import Shared
import Testing
@testable import Backend

@Suite(.serialized)
struct DistrictUsecaseTest {
    @Test
    func query_正常() async throws {
        var inactiveDistrict = District.mock(id: "district-2", festivalId: "festival-1")
        inactiveDistrict.isActive = false
        let districts = [District.mock(id: "district-1", festivalId: "festival-1"), inactiveDistrict]
        let repository = DistrictRepositoryMock(queryHandler: { _ in districts })
        let subject = make(
            districtRepository: repository
        )

        let result = try await subject.query(by: "festival-1", user: .guest)

        #expect(result == [districts[0]])
        #expect(repository.queryCallCount == 1)
    }

    @Test
    func query_正常_対象祭の本部は非参加地区を含む全件を返す() async throws {
        var inactiveDistrict = District.mock(id: "district-2", festivalId: "festival-1")
        inactiveDistrict.isActive = false
        let districts = [District.mock(id: "district-1", festivalId: "festival-1"), inactiveDistrict]
        let repository = DistrictRepositoryMock(queryHandler: { _ in districts })
        let subject = make(districtRepository: repository)

        let result = try await subject.query(by: "festival-1", user: .headquarter("festival-1"))

        #expect(result == districts)
        #expect(repository.queryCallCount == 1)
    }

    @Test("LightまたはDarkの一時画像が不正ならDistrict Repositoryを更新しない")
    func put_rejectsInvalidVariantBeforeRepositoryWrite() async {
        let lightKey = "temporary/festivals/festival-1/districts/district-1/light.jpg"
        let darkKey = "temporary/festivals/festival-1/districts/district-1/dark.jpg"
        let oldImage = ImagePath(
            light: "https://cdn.example/old-light.jpg?v=7",
            dark: "https://cdn.example/old-dark.jpg?v=8"
        )
        let current = District(id: "district-1", name: "District", festivalId: "festival-1", image: oldImage)
        let incoming = DistrictPack(
            district: District(
                id: current.id,
                name: current.name,
                festivalId: current.festivalId,
                image: ImagePath(light: lightKey, dark: darkKey)
            ),
            performances: []
        )

        for invalidKey in [lightKey, darkKey] {
            let repository = DistrictRepositorySpy(districts: [current])
            let imageStorage = ImageStorageClientSpy(validationFailures: [invalidKey])

            await #expect(throws: Error.self) {
                try await withDependencies {
                    $0[DistrictRepositoryKey.self] = repository
                    $0[ImageStorageClientKey.self] = imageStorage
                } operation: {
                    try await DistrictUsecase().put(id: current.id, item: incoming, user: .district(current.id))
                }
            }

            #expect(await repository.updateItems.isEmpty)
            #expect(await repository.storedDistrict(id: current.id)?.image == oldImage)
            #expect(await imageStorage.publishCalls.isEmpty)
        }
    }

    @Test("18 byteの不正JPEGならDistrictの公開コピーとRepository更新をしない")
    func put_rejectsMalformedJPEGWithoutPublishingOrRepositoryWrite() async {
        let temporaryKey = "temporary/festivals/festival-1/districts/district-1/light.jpg"
        let malformedJPEG = Data([
            0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x08, 0x08, 0x00, 0x01,
            0x00, 0x01, 0x00, 0xFF, 0xDA, 0x00, 0x02, 0xFF, 0xD9
        ])
        let oldImage = ImagePath(
            light: "https://cdn.example/old-light.jpg?v=7",
            dark: "https://cdn.example/old-dark.jpg?v=8"
        )
        let current = District(id: "district-1", name: "District", festivalId: "festival-1", image: oldImage)
        let repository = DistrictRepositorySpy(districts: [current])
        let imageStorage = ImageStorageClientSpy(temporaryImageData: [temporaryKey: malformedJPEG])
        let pack = DistrictPack(
            district: District(
                id: current.id,
                name: current.name,
                festivalId: current.festivalId,
                image: ImagePath(light: temporaryKey, dark: oldImage.dark)
            ),
            performances: []
        )

        #expect(malformedJPEG.count == 18)
        await #expect(throws: Error.self) {
            try await withDependencies {
                $0[DistrictRepositoryKey.self] = repository
                $0[ImageStorageClientKey.self] = imageStorage
            } operation: {
                try await DistrictUsecase().put(id: current.id, item: pack, user: .district(current.id))
            }
        }

        #expect(await imageStorage.validationKeys == [temporaryKey])
        #expect(await imageStorage.publishCalls.isEmpty)
        #expect(await repository.updateItems.isEmpty)
        #expect(await repository.storedDistrict(id: current.id)?.image == oldImage)
    }

    @Test("不正なtemporary pathはDistrictを更新せずに拒否する")
    func put_rejectsUntrustedImagePathsWithoutChangingStoredImage() async {
        let oldImage = ImagePath(
            light: "https://cdn.example/old-light.jpg?v=7",
            dark: "https://cdn.example/old-dark.jpg?v=8"
        )
        let current = District(id: "district-1", name: "District", festivalId: "festival-1", image: oldImage)

        for path in [
            "temporary/festivals/another/districts/district-1/light.jpg",
            "temporary/festivals/festival-1/districts/district-1/dark.jpg",
            "https://external.example/image.jpg"
        ] {
            let repository = DistrictRepositorySpy(districts: [current])
            let imageStorage = ImageStorageClientSpy()
            let incoming = DistrictPack(
                district: District(
                    id: current.id,
                    name: current.name,
                    festivalId: current.festivalId,
                    image: ImagePath(light: path, dark: oldImage.dark)
                ),
                performances: []
            )

            await #expect(throws: Error.self) {
                try await withDependencies {
                    $0[DistrictRepositoryKey.self] = repository
                    $0[ImageStorageClientKey.self] = imageStorage
                } operation: {
                    try await DistrictUsecase().put(id: current.id, item: incoming, user: .district(current.id))
                }
            }

            #expect(await repository.updateItems.isEmpty)
            #expect(await repository.storedDistrict(id: current.id)?.image == oldImage)
            #expect(await imageStorage.validationKeys.isEmpty)
            #expect(await imageStorage.publishCalls.isEmpty)
        }
    }

    @Test
    func get_正常() async throws {
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        let performances = [Performance.mock(id: "perf-1", districtId: district.id)]
        var lastCalledDistrictId: String?
        let districtRepository = DistrictRepositoryMock(getHandler: { id in
            lastCalledDistrictId = id
            return district
        })
        let performanceRepository = PerformanceRepositoryMock(queryHandler: { _ in performances })

        let subject = make(
            districtRepository: districtRepository,
            performanceRepository: performanceRepository,
            authManagerFactory: { throw TestError.unimplemented }
        )

        let result = try await subject.get(district.id)

        #expect(result.district == district)
        #expect(result.performances == performances)
        #expect(lastCalledDistrictId == district.id)
        #expect(districtRepository.getCallCount == 1)
        #expect(performanceRepository.queryCallCount == 1)
    }

    @Test
    func post_異常_権限不一致() async {
        let subject = make()

        await #expect(throws: Error.unauthorized()) {
            _ = try await subject.post(
                user: .guest,
                headquarterId: "festival-1",
                newDistrictName: "new",
                email: "a@example.com"
            )
        }
    }

    @Test
    func post_正常() async throws {
        let festival = Festival.mock(id: "festival_2026")
        let expectedDistrictId = "festival_new"
        var posted: District?
        var lastCalledFestivalId: String?

        let manager = AuthManagerMock(
            createHandler: { username, _ in
                #expect(username == expectedDistrictId)
                return .district(username)
            }
        )

        let subject = make(
            districtRepository: .init(
                getHandler: { id in
                    if id == festival.id { return District.mock(id: "ignored", festivalId: festival.id) /* unused */ }
                    return nil
                },
                postHandler: { item in
                    posted = item
                    return item
                }
            ),
            festivalRepository: .init(getHandler: { id in
                lastCalledFestivalId = id
                #expect(id == festival.id)
                return festival
            }),
            authManagerFactory: { manager }
        )

        let result = try await subject.post(
            user: .headquarter(festival.id),
            headquarterId: festival.id,
            newDistrictName: "new",
            email: "district@example.com"
        )

        #expect(manager.createCallCount == 1)
        #expect(lastCalledFestivalId == festival.id)
        #expect(posted?.id == expectedDistrictId)
        #expect(posted?.isActive == true)
        #expect(result.district.id == expectedDistrictId)
        #expect(result.performances.isEmpty)
    }

    @Test
    func postReissue_正常() async throws {
        let festival = Festival.mock(id: "festival_2026")
        let districtId = "festival_new"
        let district = District.mock(id: districtId, festivalId: festival.id)
        let performances = [Performance.mock(id: "perf-1", districtId: districtId)]

        var deletedUsername: String?
        var createdUsername: String?
        var createdEmail: String?

        let manager = AuthManagerMock(
            createHandler: { username, email in
                createdUsername = username
                createdEmail = email
                return .district(username)
            },
            deleteHandler: { username in
                deletedUsername = username
            }
        )

        let districtRepository = DistrictRepositoryMock(
            getHandler: { id in
                if id == districtId { return district }
                return nil
            },
            postHandler: { item in
                Issue.record("reissue=true では district post されない想定: \(item.id)")
                return item
            }
        )

        let subject = make(
            districtRepository: districtRepository,
            performanceRepository: .init(queryHandler: { id in
                #expect(id == districtId)
                return performances
            }),
            authManagerFactory: { manager }
        )

        let result = try await subject.postReissue(
            user: .headquarter(festival.id),
            districtId: districtId,
            email: "reissue@example.com"
        )

        #expect(manager.deleteCallCount == 1)
        #expect(manager.createCallCount == 1)
        #expect(deletedUsername == districtId)
        #expect(createdUsername == districtId)
        #expect(createdEmail == "reissue@example.com")
        #expect(districtRepository.postCallCount == 0)
        #expect(result.district == district)
        #expect(result.performances == performances)
    }

    @Test
    func postReissue_異常_再発行対象が存在しない() async {
        let festival = Festival.mock(id: "festival_2026")
        let manager = AuthManagerMock(
            createHandler: { _, _ in .district("unused") },
            deleteHandler: { _ in }
        )

        let subject = make(
            districtRepository: .init(getHandler: { _ in nil }),
            authManagerFactory: { manager }
        )

        await #expect(throws: Error.notFound("再発行対象の地区が見つかりません")) {
            _ = try await subject.postReissue(
                user: .headquarter(festival.id),
                districtId: "festival_new",
                email: "reissue@example.com"
            )
        }

        #expect(manager.deleteCallCount == 0)
        #expect(manager.createCallCount == 0)
    }

    @Test
    func postReissue_異常_権限不一致() async throws {
        let festival = Festival.mock(id: "festival_2026")
        let district = District.mock(id: "festival_new", festivalId: festival.id)
        let manager = AuthManagerMock(
            createHandler: { _, _ in .district("unused") },
            deleteHandler: { _ in }
        )

        let subject = make(
            districtRepository: .init(getHandler: { _ in district }),
            authManagerFactory: { manager }
        )

        await #expect(throws: Error.unauthorized()) {
            _ = try await subject.postReissue(
                user: .guest,
                districtId: district.id,
                email: "reissue@example.com"
            )
        }
    }

    @Test
    func put_正常_地区権限は編集可能項目のみ反映() async throws {
        let nowYear = SimpleDate.now.year
        let current = District(
            id: "district-1",
            name: "old",
            festivalId: "festival-1",
            order: 9,
            group: "A",
            description: "old desc",
            base: .init(latitude: 35, longitude: 139),
            area: [.init(latitude: 35, longitude: 139)],
            image: .init(light: "old.png", dark: nil),
            visibility: .all,
            isEditable: false
        )
        let incoming = District(
            id: "district-1",
            name: "new",
            festivalId: "festival-1",
            order: 1,
            group: "B",
            description: "new desc",
            base: .init(latitude: 36, longitude: 140),
            area: [.init(latitude: 36, longitude: 140)],
            image: current.image,
            visibility: .admin,
            isEditable: true
        )
        var merged: District?
        var lastCalledGetId: String?
        var lastCalledPutId: String?
        let updatedRouteCollector = RouteUpdateCollector()
        let districtRepository = DistrictRepositoryMock(
            getHandler: { id in
                lastCalledGetId = id
                return current
            },
            updateHandler: { item in
                lastCalledPutId = item.id
                merged = item
                return item
            }
        )
        let performanceRepository = PerformanceRepositoryMock(queryHandler: { _ in [] })
        let currentEdition = Edition(id: "edition-\(nowYear)", festivalId: current.festivalId, year: nowYear)
        let currentYearPeriod = Period.mock(
            id: "period-\(nowYear)", editionId: currentEdition.id, date: .init(year: nowYear, month: 1, day: 1))
        let lastYearPeriod = Period.mock(
            id: "period-\(nowYear - 1)", editionId: "edition-\(nowYear - 1)",
            date: .init(year: nowYear - 1, month: 1, day: 1))
        let periodRepository = PeriodRepositoryMock(
            queryByEditionHandler: { editionId in
                #expect(editionId == currentEdition.id)
                return [currentYearPeriod]
            },
            queryByYearHandler: { _, year in
                if year == nowYear + 1 { return [] }
                if year == nowYear { return [currentYearPeriod] }
                if year == nowYear - 1 { return [lastYearPeriod] }
                return []
            }
        )
        let routeRepository = RouteRepositoryMock(
            queryByYearHandler: { _, year in
                guard year == nowYear else { return [] }
                return [
                    Route.mock(id: "route-1", districtId: current.id, periodId: currentYearPeriod.id, visibility: .all),
                    Route.mock(
                        id: "route-2", districtId: current.id, periodId: currentYearPeriod.id, visibility: .route)
                ]
            },
            putHandler: {
                updatedRouteCollector.append($0)
                return $0
            }
        )

        let subject = make(
            districtRepository: districtRepository,
            routeRepository: routeRepository,
            periodRepository: periodRepository,
            editionRepository: EditionRepositorySpy(getHandler: { _ in currentEdition }),
            performanceRepository: performanceRepository,
            authManagerFactory: { throw TestError.unimplemented }
        )

        let result = try await subject.put(
            id: current.id,
            item: .mock(district: incoming, performances: []),
            user: .district(current.id)
        )

        #expect(merged?.name == "new")
        #expect(merged?.description == "new desc")
        #expect(merged?.visibility == .admin)
        #expect(merged?.order == 9)
        #expect(merged?.group == "A")
        #expect(merged?.isEditable == false)
        #expect(merged?.isActive == current.isActive)
        #expect(result.district.order == 9)
        #expect(result.district.name == "new")
        #expect(lastCalledGetId == current.id)
        #expect(lastCalledPutId == current.id)
        #expect(districtRepository.getCallCount == 1)
        #expect(districtRepository.updateCallCount == 1)
        #expect(periodRepository.queryByYearCallCount == 4)
        #expect(periodRepository.queryByEditionCallCount == 1)
        #expect(routeRepository.queryByYearCallCount == 2)
        #expect(routeRepository.putCallCount == 2)
        let updatedRoutes = updatedRouteCollector.values
        #expect(updatedRoutes.count == 2)
        #expect(updatedRoutes.allSatisfy { $0.visibility == .admin })
        #expect(performanceRepository.queryCallCount == 1)
    }

    @Test("visibility更新はロック取得後のRoute一覧だけを更新する")
    func put_並行して日程とRouteが削除された後は最新一覧だけ更新() async throws {
        let nowYear = SimpleDate.now.year
        let current = District.mock(id: "district-1", festivalId: "festival-1", visibility: .all)
        let incoming = District.mock(id: current.id, festivalId: current.festivalId, visibility: .admin)
        let edition = Edition(id: "edition-\(nowYear)", festivalId: current.festivalId, year: nowYear)
        let removedPeriod = Period.mock(
            id: "period-removed", editionId: edition.id, date: .init(year: nowYear, month: 1, day: 1))
        let retainedPeriod = Period.mock(
            id: "period-retained", editionId: edition.id, date: .init(year: nowYear, month: 2, day: 1))
        let removedRoute = Route.mock(
            id: "route-removed", districtId: current.id, periodId: removedPeriod.id, visibility: .all)
        let retainedRoute = Route.mock(
            id: "route-retained", districtId: current.id, periodId: retainedPeriod.id, visibility: .all)
        var deletionCompleted = false
        let periodRepository = PeriodRepositoryMock(
            queryByEditionHandler: { editionId in
                #expect(editionId == edition.id)
                return deletionCompleted ? [retainedPeriod] : [removedPeriod, retainedPeriod]
            },
            queryByYearHandler: { _, year in
                if year == nowYear + 1 { return [] }
                if year == nowYear {
                    return deletionCompleted ? [retainedPeriod] : [removedPeriod, retainedPeriod]
                }
                return []
            }
        )
        let updatedRouteCollector = RouteUpdateCollector()
        let routeRepository = RouteRepositoryMock(
            queryByYearHandler: { _, year in
                guard year == nowYear else { return [] }
                return deletionCompleted ? [retainedRoute] : [removedRoute, retainedRoute]
            },
            putHandler: {
                updatedRouteCollector.append($0)
                return $0
            }
        )
        let editionRepository = EditionRepositorySpy(
            getHandler: { _ in edition },
            acquireWriteLockHandler: { _, _, editionId, forDeletion in
                #expect(editionId == edition.id)
                #expect(!forDeletion)
                deletionCompleted = true
                return EditionWriteLock(editionId: editionId, token: "visibility-lock")
            }
        )
        let subject = make(
            districtRepository: .init(getHandler: { _ in current }, updateHandler: { $0 }),
            routeRepository: routeRepository,
            periodRepository: periodRepository,
            editionRepository: editionRepository,
            performanceRepository: .init(queryHandler: { _ in [] }),
            authManagerFactory: { throw TestError.unimplemented }
        )

        _ = try await subject.put(
            id: current.id,
            item: .mock(district: incoming, performances: []),
            user: .district(current.id)
        )

        #expect(periodRepository.queryByYearCallCount == 4)
        #expect(periodRepository.queryByEditionCallCount == 1)
        #expect(routeRepository.queryByYearCallCount == 2)
        #expect(routeRepository.putCallCount == 1)
        let updatedRoutes = updatedRouteCollector.values
        #expect(updatedRoutes.map(\.id) == [retainedRoute.id])
        #expect(updatedRoutes.allSatisfy { $0.visibility == .admin })
    }

    @Test
    func put_正常_地区権限_visibility不変ならRoute更新しない() async throws {
        let current = District.mock(id: "district-1", festivalId: "festival-1", visibility: .route)
        let incoming = District.mock(id: "district-1", festivalId: "festival-1", visibility: .route)

        let districtRepository = DistrictRepositoryMock(
            getHandler: { _ in current },
            updateHandler: { _ in incoming }
        )
        let routeRepository = RouteRepositoryMock(
            queryByYearHandler: { _, _ in
                Issue.record("route queryByYear should not be called when visibility is unchanged")
                return []
            },
            putHandler: { route in
                Issue.record("route put should not be called when visibility is unchanged: \(route.id)")
                return route
            }
        )

        let subject = make(
            districtRepository: districtRepository,
            routeRepository: routeRepository,
            periodRepository: .init(queryByYearHandler: { _, _ in [] }),
            performanceRepository: .init(queryHandler: { _ in [] }),
            authManagerFactory: { throw TestError.unimplemented }
        )

        _ = try await subject.put(
            id: current.id,
            item: .mock(district: incoming, performances: []),
            user: .district(current.id)
        )

        #expect(routeRepository.queryByYearCallCount == 0)
        #expect(routeRepository.putCallCount == 0)
    }

    @Test
    func put_正常_本部権限は管理項目のみ反映() async throws {
        let current = District.mock(id: "district-1", festivalId: "festival-1", name: "old", visibility: .all)
        var incoming = District.mock(id: current.id, festivalId: "festival-other", name: "new", visibility: .admin)
        incoming.order = 5
        incoming.group = "B"
        incoming.isEditable = false
        incoming.isActive = false
        var merged: District?
        var lastCalledGetId: String?
        var lastCalledPutId: String?
        let districtRepository = DistrictRepositoryMock(
            getHandler: { id in
                lastCalledGetId = id
                return current
            },
            updateHandler: { item in
                lastCalledPutId = item.id
                merged = item
                return item
            }
        )

        let subject = make(
            districtRepository: districtRepository,
            authManagerFactory: { throw TestError.unimplemented }
        )

        let result = try await subject.put(id: current.id, district: incoming, user: .headquarter(current.festivalId))

        #expect(merged?.name == "old")
        #expect(merged?.visibility == .all)
        #expect(merged?.order == 5)
        #expect(merged?.group == "B")
        #expect(merged?.isEditable == false)
        #expect(merged?.isActive == false)
        #expect(merged?.festivalId == current.festivalId)
        #expect(result.order == 5)
        #expect(result.id == current.id)
        #expect(lastCalledGetId == current.id)
        #expect(lastCalledPutId == current.id)
        #expect(districtRepository.getCallCount == 1)
        #expect(districtRepository.updateCallCount == 1)
    }

    @Test
    func put_異常_保存済み祭典が異なる本部はpayloadの祭典IDで権限を得られない() async {
        let current = District.mock(id: "district-1", festivalId: "festival-owner")
        let incoming = District.mock(id: current.id, festivalId: "festival-attacker")
        let repository = DistrictRepositoryMock(getHandler: { _ in current })
        let subject = make(districtRepository: repository)

        await #expect(throws: Error.unauthorized("アクセス権限がありません")) {
            _ = try await subject.put(
                id: current.id,
                district: incoming,
                user: .headquarter("festival-attacker")
            )
        }

        #expect(repository.getCallCount == 1)
        #expect(repository.updateCallCount == 0)
    }

    @Test("非参加町管理者の更新は副作用より前に401で拒否する")
    func put_非参加地区は401で拒否() async {
        var district = District.mock(id: "district-1", festivalId: "festival-1")
        district.isActive = false
        let repository = DistrictRepositoryMock(getHandler: { _ in district }, updateHandler: { $0 })
        let subject = make(districtRepository: repository)
        let pack = DistrictPack(district: district, performances: [])

        await #expect(throws: Error.unauthorized("アクセス権限がありません")) {
            _ = try await subject.put(id: district.id, item: pack, user: .district(district.id))
        }

        #expect(repository.getCallCount == 1)
        #expect(repository.updateCallCount == 0)
    }

    @Test
    func query_異常_依存エラーを透過() async {
        let subject = make(
            districtRepository: .init(queryHandler: { _ in throw TestError.intentional }),
            authManagerFactory: { throw TestError.unimplemented }
        )

        await #expect(throws: TestError.intentional) {
            _ = try await subject.query(by: "festival-1", user: .guest)
        }
    }
}

private extension DistrictUsecaseTest {
    func make(
        districtRepository: DistrictRepositoryMock = .init(),
        routeRepository: RouteRepositoryMock = .init(),
        periodRepository: PeriodRepositoryMock = .init(),
        editionRepository: EditionRepositoryProtocol = EditionRepositorySpy(),
        festivalRepository: FestivalRepositoryMock = .init(),
        performanceRepository: PerformanceRepositoryMock = .init(),
        authManagerFactory: @escaping AuthManagerFactory = { throw TestError.unimplemented }
    ) -> DistrictUsecase {
        withDependencies {
            $0[DistrictRepositoryKey.self] = districtRepository
            $0[RouteRepositoryKey.self] = routeRepository
            $0[PeriodRepositoryKey.self] = periodRepository
            $0[EditionRepositoryKey.self] = editionRepository
            $0[FestivalRepositoryKey.self] = festivalRepository
            $0[PerformanceRepositoryKey.self] = performanceRepository
            $0[AuthManagerFactoryKey.self] = authManagerFactory
        } operation: {
            DistrictUsecase()
        }
    }
}
