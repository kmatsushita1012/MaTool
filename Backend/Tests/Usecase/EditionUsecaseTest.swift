Warning: truncated output (original token count: 18695)
Total output lines: 1464

import Foundation
import Dependencies
import Shared
import Testing
@testable import Backend

struct EditionUsecaseTest {
    @Test
    func query_有効Edition未設定時はnilを返す() async throws {
        let festival = Festival.mock(id: "festival-1")
        let editions = [
            Edition(id: "edition-2027", festivalId: festival.id, year: 2027),
            Edition(id: "edition-2026", festivalId: festival.id, year: 2026)
        ]
        let activeRepository = ActiveEditionRepositorySpy()
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: EditionRepositorySpy(queryHandler: { _ in editions }),
            activeEditionRepository: activeRepository
        )

        let response = try await subject.query(festivalId: festival.id, user: .headquarter(festival.id))

        #expect(response.editions.map(\.year) == [2026, 2027])
        #expect(response.activeEditionId == nil)
        #expect(activeRepository.putCallCount == 0)
    }

    @Test
    func create_空のEditionを作成し自動有効化しない() async throws {
        let festival = Festival.mock(id: "festival-1")
        var created: Edition?
        let activeRepository = ActiveEditionRepositorySpy()
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: EditionRepositorySpy(postHandler: { edition in
                created = edition
                return edition
            }),
            activeEditionRepository: activeRepository
        )

        let pack = try await subject.create(festivalId: festival.id, year: 2027, user: .headquarter(festival.id))

        #expect(pack.edition.festivalId == festival.id)
        #expect(pack.edition.year == 2027)
        #expect(!pack.edition.id.isEmpty)
        #expect(pack.periods.isEmpty)
        #expect(created == pack.edition)
        #expect(activeRepository.putCallCount == 0)
    }

    @Test
    func create_同一年が存在すれば409にする() async {
        let festival = Festival.mock(id: "festival-1")
        let existingEdition = Edition(id: "edition-2027", festivalId: festival.id, year: 2027)
        let editionRepository = EditionRepositorySpy(
            getByYearHandler: { _, _ in existingEdition }
        )
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: editionRepository
        )

        await #expect(throws: Error.conflict("この祭典には同じ年度のEditionがすでに存在します。")) {
            _ = try await subject.create(festivalId: festival.id, year: 2027, user: .headquarter(festival.id))
        }
        #expect(editionRepository.postCallCount == 0)
    }

    @Test
    func put_差分削除でRouteと子要素を削除し再試行できる() async throws {
        let festival = Festival.mock(id: "festival-1")
        let edition = Edition(id: "edition-2026", festivalId: festival.id, year: 2026)
        let existing = period(id: "period-1", edition: edition)
        let removed = period(id: "period-2", edition: edition)
        var updated = existing
        updated.title = "更新済み"
        let added = period(id: "period-3", edition: edition, start: .init(hour: 10, minute: 0))
        let firstDistrict = District.mock(id: "district-1", festivalId: festival.id)
        let secondDistrict = District.mock(id: "district-2", festivalId: festival.id)
        let route1 = Route.mock(id: "route-1", districtId: firstDistrict.id, periodId: removed.id)
        let unrelatedRoute = Route.mock(id: "route-other", districtId: firstDistrict.id, periodId: "another-period")
        let route2 = Route.mock(id: "route-2", districtId: secondDistrict.id, periodId: removed.id)
        var storedPeriods: [Period] = [existing, removed]
        var failedOnce = false
        let periodRepository = PeriodRepositorySpy(
            getHandler: { id in storedPeriods.first(where: { $0.id == id }) },
            queryByEditionHandler: { _ in storedPeriods },
            putHandler: { item in
                if item.id == added.id && !failedOnce {
                    failedOnce = true
                    throw TestError.intentional
                }
                storedPeriods.removeAll(where: { $0.id == item.id })
                storedPeriods.append(item)
                return item
            },
            deleteHandler: { id in storedPeriods.removeAll(where: { $0.id == id }) }
        )
        let routeRepository = RouteManagementRepositorySpy(queryHandler: { districtId in
            districtId == firstDistrict.id ? [route1, unrelatedRoute] : [route2]
        })
        let pointRepository = PointManagementRepositorySpy()
        let passageRepository = PassageManagementRepositorySpy()
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: EditionRepositorySpy(getByYearHandler: { _, _ in edition }),
            periodRepository: periodRepository,
            districtRepository: DistrictManagementRepositorySpy(queryHandler: { _ in [firstDistrict, secondDistrict] }),
            routeRepository: routeRepository,
            pointRepository: pointRepository,
            passageRepository: passageRepository
        )
        let pack = EditionPack(edition: edition, periods: [updated, added])

        await #expect(throws: TestError.intentional) {
            _ = try await subject.put(
                festivalId: festival.id, year: edition.year, pack: pack, user: .headquarter(festival.id))
        }
        let savedPack = try await subject.put(
            festivalId: festival.id, year: edition.year, pack: pack, user: .headquarter(festival.id))

        #expect(periodRepository.deletedIDs == [removed.id])
        #expect(routeRepository.deletedIDs == [route1.id, route2.id])
        #expect(pointRepository.deletedRouteIDs == [route1.id, route2.id])
        #expect(passageRepository.deletedRouteIDs == [route1.id, route2.id])
        #expect(savedPack.periods == [updated, added])
    }

    @Test
    func put_日付変更後もIDとEdition所属を維持して再取得する() async throws {
        let festival = Festival.mock(id: "festival-1")
        let edition = Edition(id: "edition-2026", festivalId: festival.id, year: 2026)
        let existing = period(id: "period-1", edition: edition)
        let updated = period(
            id: existing.id,
            edition: edition,
            date: .init(year: 2027, month: 3, day: 1),
            start: existing.start
        )
        var storedPeriods = [existing]
        let periodRepository = PeriodRepositorySpy(
            queryByEditionHandler: { _ in storedPeriods },
            putHandler: { period in
                storedPeriods.removeAll { $0.id == period.id }
                storedPeriods.append(period)
                return period
            }
        )
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: EditionRepositorySpy(getByYearHandler: { _, _ in edition }),
            periodRepository: periodRepository
        )

        let savedPack = try await subject.put(
            festivalId: festival.id,
            year: edition.year,
            pack: EditionPack(edition: edition, periods: [updated]),
            user: .headquarter(festival.id)
        )

        #expect(periodRepository.putCallCount == 1)
        #expect(savedPack.periods == [updated])
        #expect(savedPack.periods.first?.id == existing.id)
        #expect(savedPack.periods.first?.editionId == edition.id)
        #expect(savedPack.periods.first?.date == updated.date)
    }

    @Test
    func put_重複日時や別EditionのPeriodを拒否する() async {
        let festival = Festival.mock(id: "festival-1")
        let edition = Edition(id: "edition-2026", festivalId: festival.id, year: 2026)
        let first = period(id: "period-1", edition: edition)
        let duplicateStart = period(id: "period-2", edition: edition)
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: EditionRepositorySpy(getByYearHandler: { _, _ in edition })
        )

        await #expect(throws: Error.badRequest("同じ日時の開始時刻を持つ日程は登録できません。")) {
            _ = try await subject.put(
                festivalId: festival.id,
                year: edition.year,
                pack: EditionPack(edition: edition, periods: [first, duplicateStart]),
                user: .headquarter(festival.id)
            )
        }

        let foreignEditionPeriod = period(id: "period-foreign", edition: edition)
        let storedForeignEditionPeriod = period(
            id: foreignEditionPeriod.id, edition: edition, storedEditionId: "edition-other")
        let foreignPeriodRepository = PeriodRepositorySpy(getHandler: { id in
            id == storedForeignEditionPeriod.id ? storedForeignEditionPeriod : nil
        })
        let foreignSubject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: EditionRepositorySpy(getByYearHandler: { _, _ in edition }),
            periodRepository: foreignPeriodRepository
        )

        await #expect(throws: Error.badRequest("別のEditionに所属する日程は移動できません。")) {
            _ = try await foreignSubject.put(
                festivalId: festival.id,
                year: edition.year,
                pack: EditionPack(edition: edition, periods: [foreignEditionPeriod]),
                user: .headquarter(festival.id)
            )
        }
        #expect(foreignPeriodRepository.putCallCount == 0)
    }

    @Test("削除の認可・未存在・年度ロック競合を検証する")
    func deleteChecksAuthorizationExistenceAndLock() async {
        let festival = Festival.mock(id: "festival-1")
        let edition = Edition(id: "edition-2026", festivalId: festival.id, year: 2026)
        let editionRepository = EditionRepositorySpy(getByYearHandler: { _, _ in edition })
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: editionRepository
        )

        await #expect(throws: Error.unauthorized("ログインしてください。")) {
            try await subject.delete(festivalId: festival.id, year: edition.year, user: .guest)
        }
        await #expect(throws: Error.forbidden("対象祭典の本部ユーザーのみ操作できます。")) {
            try await subject.delete(festivalId: festival.id, year: edition.year, user: .headquarter("other"))
        }

        let missingEditionRepository = EditionRepositorySpy()
        let missingSubject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: missingEditionRepository
        )
        await #expect(throws: Error.notFound("指定されたEditionが見つかりません。")) {
            try await missingSubject.delete(
                festivalId: festival.id, year: edition.year, user: .headquarter(festival.id))
        }

        let competingEditionRepository = EditionRepositorySpy(
            getByYearHandler: { _, _ in edition },
            acquireWriteLockHandler: { _, _, _, forDeletion in
                #expect(forDeletion)
                throw Error.conflict("このEditionは別の更新または削除処理中です。")
            }
        )
        let periods = PeriodRepositorySpy()
        let competingSubject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: competingEditionRepository,
            periodRepository: periods
        )
        await #expect(throws: Error.conflict("このEditionは別の更新または削除処理中です。")) {
            try await competingSubject.delete(
                festivalId: festival.id, year: edition.year, user: .headquarter(festival.id))
        }

        #expect(editionRepository.acquiredLocks.isEmpty)
        #expect(competingEditionRepository.acquiredForDeletion == [true])
        #expect(periods.queryByEditionCallCount == 0)
    }

    @Test("Periodが0件ならActiveEditionだけ解除して年度を削除する")
    func deleteEmptyEditionDoesNotQueryDistrictsOrActivateAnotherEdition() async throws {
        let festival = Festival.mock(id: "festival-1")
        let edition = Edition(id: "edition-2026", festivalId: festival.id, year: 2026)
        let editionRepository = EditionRepositorySpy(getByYearHandler: { _, _ in edition })
        let activeEditionRepository = ActiveEditionRepositorySpy()
        let periodRepository = PeriodRepositorySpy(queryByEditionHandler: { _ in [] })
        let districtRepository = DistrictManagementRepositorySpy()
        let routeRepository = RouteManagementRepositorySpy()
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: editionRepository,
            activeEditionRepository: activeEditionRepository,
            periodRepository: periodRepository,
            districtRepository: districtRepository,
            routeRepository: routeRepository
        )

        try await subject.delete(festivalId: festival.id, year: edition.year, user: .headquarter(festival.id))

        #expect(activeEditionRepository.deletedEditionIDs == [edition.id])
        #expect(activeEditionRepository.putCallCount == 0)
        #expect(periodRepository.queryByEditionCallCount == 1)
        #expect(periodRepository.deletedIDs.isEmpty)
        #expect(districtRepository.queryCallCount == 0)
        #expect(routeRepository.queriedEditionIDs.isEmpty)
        #expect(editionRepository.acquiredForDeletion == [true])
        #expect(editionRepository.deletedEditions.map(\.editionId) == [edition.id])
    }

    @Test("複数地区の全Routeと子要素を削除し別年度Routeを保護する")
    func deleteEditionCascadesOnlyItsPeriodsRoutesAndChildren() async throws {
        let festival = Festival.mock(id: "festival-1")
        let edition = Edition(id: "edition-2026", festivalId: festival.id, year: 2026)
        let firstPeriod = period(id: "period-1", edition: edition)
        let secondPeriod = period(id: "period-2", edition: edition, date: .init(year: 2026, month: 2, day: 23))
        let firstDistrict = District.mock(id: "district-1", festivalId: festival.id)
        let secondDistrict = District.mock(id: "district-2", festivalId: festival.id)
        let firstRoute = Route.mock(id: "route-1", districtId: firstDistrict.id, periodId: firstPeriod.id)
        let secondRoute = Route.mock(id: "route-2", districtId: secondDistrict.id, periodId: secondPeriod.id)
        let otherEditionRoute = Route.mock(id: "route-other", districtId: firstDistrict.id, periodId: "period-other")
        let periodRepository = PeriodRepositorySpy(
            queryByEditionHandler: { _ in [firstPeriod, secondPeriod] }
        )
        let districtRepository = DistrictManagementRepositorySpy(queryHandler: { _ in
            [firstDistrict, secondDistrict]
        })
        let routeRepository = RouteManagementRepositorySpy(queryHandler: { districtId in
            districtId == firstDistrict.id ? [firstRoute, otherEditionRoute] : [secondRoute]
        })
        let pointRepository = PointManagementRepositorySpy()
        let passageRepository = PassageManagementRepositorySpy()
        let editionRepository = EditionRepositorySpy(getByYearHandler: { _, _ in edition })
        let activeEditionRepository = ActiveEditionRepositorySpy()
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: editionRepository,
            activeEditionRepository: activeEditionRepository,
            periodRepository: periodRepository,
            districtRepository: districtRepository,
            routeRepository: routeRepository,
            pointRepository: pointRepository,
            passageRepository: passageRepository
        )

        try await subject.delete(festivalId: festival.id, year: edition.year, user: .headquarter(festival.id))

        #expect(districtRepository.queryCallCount == 1)
        #expect(routeRepository.queriedEditionIDs == [edition.id, edition.id])
        #expect(routeRepository.deletedIDs == [firstRoute.id, secondRoute.id])
        #expect(pointRepository.deletedRouteIDs == [firstRoute.id, secondRoute.id])
        #expect(passageRepository.deletedRouteIDs == [firstRoute.id, secondRoute.id])
        #expect(periodRepository.deletedIDs == [firstPeriod.id, secondPeriod.id])
        #expect(editionRepository.deletedEditions.map(\.editionId) == [edition.id])
        #expect(activeEditionRepository.putCallCount == 0)
    }

    @Test("途中失敗を再試行すると削除を完了する")
    func deleteCanResumeAfterPartialFailure() async throws {
        let festival = Festival.mock(id: "festival-1")
        let edition = Edition(id: "edition-2026", festivalId: festival.id, year: 2026)
        let targetPeriod = period(id: "period-1", edition: edition)
        let district = District.mock(id: "district-1", festivalId: festival.id)
        let route = Route.mock(id: "route-1", districtId: district.id, periodId: targetPeriod.id)
        var shouldFail = true
        let routeRepository = RouteManagementRepositorySpy(
            queryHandler: { _ in [route] },
            deleteHandler: { _ in
                if shouldFail {
                    shouldFail = false
                    throw TestError.intentional
                }
            }
        )
        let editionRepository = EditionRepositorySpy(getByYearHandler: { _, _ in edition })
        let periodRepository = PeriodRepositorySpy(queryByEditionHandler: { _ in [targetPeriod] })
        let activeEditionRepository = ActiveEditionRepositorySpy()
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: editionRepository,
            activeEditionRepository: activeEditionRepository,
            periodRepository: periodRepository,
            districtRepository: DistrictManagementRepositorySpy(queryHandler: { _ in [district] }),
            routeRepository: routeRepository
        )

        await #expect(throws: TestError.intentional) {
            try await subject.delete(festivalId: festival.id, year: edition.year, user: .headquarter(festival.id))
        }
        #expect(editionRepository.deletedEditions.isEmpty)
        #expect(editionRepository.releasedLocks.map(\.editionId) == [edition.id])
        #expect(periodRepository.deletedIDs.isEmpty)

        try await subject.delete(festivalId: festival.id, year: edition.year, user: .headquarter(festival.id))

        #expect(editionRepository.acquiredForDeletion == [true, true])
        #expect(activeEditionRepository.deletedEditionIDs == [edition.id, edition.id])
        #expect(routeRepository.deletedIDs == [route.id, route.id])
        #expect(periodRepository.deletedIDs == [targetPeriod.id])
        #expect(editionRepository.deletedEditions.map(\.editionId) == [edition.id])
    }

    @Test
    func putActive_過去Editionへの切り戻しを許可する() async throws {
        let festival = Festival.mock(id: "festival-1")
        let previousEdition = Edition(id: "edition-2024", festivalId: festival.id, year: 2024)
        var current: ActiveEdition?
        let activeRepository = ActiveEditionRepositorySpy(putHandler: {
            current = $0; return $0
        })
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            edition…8695 tokens truncated…            festivalId: festival.id,
            ownerId: "advertiser-recent",
            banner: try storeImageURL(storeId: "store-recent", festivalId: festival.id, variant: .banner)
        )
        let otherFestivalStore = makeStore(
            id: "store-other", festivalId: "festival-other", ownerId: "advertiser-1",
            banner: "https://cdn.example/other.jpg")
        let oldPayment = PurchaseHistoryItem(
            transactionId: "purchase-old", productId: "sponsorship.gold.single",
            purchasedAt: Date.now.addingTimeInterval(-2 * 365 * 24 * 60 * 60),
            plan: .gold, festivalId: festival.id, editionId: previous.id
        )
        let recentOtherFestivalPayment = PurchaseHistoryItem(
            transactionId: "purchase-other", productId: "sponsorship.gold.single",
            purchasedAt: Date.now, plan: .gold, festivalId: "festival-other", editionId: "edition-other"
        )
        let recentFestivalPayment = PurchaseHistoryItem(
            transactionId: "purchase-recent", productId: "sponsorship.gold.single",
            purchasedAt: Date.now.addingTimeInterval(-30 * 24 * 60 * 60),
            plan: .gold, festivalId: festival.id, editionId: previous.id
        )
        let purchase = annualPurchase(
            transactionId: "unused", originalTransactionId: "unused-series",
            ownerId: "unused", edition: previous
        )
        let stores = StoreRepositorySpy(stores: [firstStore, secondStore, recentlyChargedStore, otherFestivalStore])
        let imageStorage = ImageStorageClientSpy()
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: EditionRepositorySpy(getHandler: { id in [previous, next].first { $0.id == id } }),
            activeEditionRepository: ActiveEditionRepositorySpy(getHandler: { _ in
                ActiveEdition(festivalId: festival.id, editionId: previous.id)
            }),
            sponsorshipRepository: SponsorshipRepositorySpy(),
            purchaseRepository: PurchaseRepositorySpy(
                records: [purchase.record],
                advertiserHistoryItems: [oldPayment, recentOtherFestivalPayment],
                advertiserHistoryByOwner: ["advertiser-recent": [recentFestivalPayment]]
            ),
            appStoreClient: appStoreClient(for: purchase.verified),
            storeRepository: stores,
            imageStorageClient: imageStorage
        )

        _ = try await subject.putActive(festivalId: festival.id, editionId: next.id, user: .headquarter(festival.id))

        let deletedKeys = await imageStorage.deletionKeys
        #expect(
            Set(deletedKeys) == [
                try ImageObjectKey(
                    target: .init(type: .store, id: firstStore.id, variant: .banner), festivalId: festival.id
                ).permanent,
                try ImageObjectKey(
                    target: .init(type: .store, id: firstStore.id, variant: .interstitial), festivalId: festival.id
                ).permanent,
                try ImageObjectKey(
                    target: .init(type: .store, id: secondStore.id, variant: .banner), festivalId: festival.id
                ).permanent
            ])
        #expect(await stores.snapshot(id: firstStore.id)?.bannerImagePath == nil)
        #expect(await stores.snapshot(id: firstStore.id)?.interstitialImagePath == nil)
        #expect(await stores.snapshot(id: secondStore.id)?.bannerImagePath == nil)
        #expect(
            await stores.snapshot(id: recentlyChargedStore.id)?.bannerImagePath == recentlyChargedStore.bannerImagePath)
        #expect(await stores.snapshot(id: otherFestivalStore.id)?.bannerImagePath == otherFestivalStore.bannerImagePath)
    }

    @Test("広告主×祭典の購入履歴がなければ画像を削除しない")
    func putActiveKeepsImagesWhenAdvertiserHasNoFestivalPurchaseHistory() async throws {
        let festival = Festival.mock(id: "festival-1")
        let previous = Edition(id: "edition-2026", festivalId: festival.id, year: 2026)
        let next = Edition(id: "edition-2027", festivalId: festival.id, year: 2027)
        let imagePath = try storeImageURL(storeId: "store-1", festivalId: festival.id, variant: .banner)
        let store = makeStore(id: "store-1", festivalId: festival.id, ownerId: "advertiser-1", banner: imagePath)
        let stores = StoreRepositorySpy(store: store)
        let imageStorage = ImageStorageClientSpy()
        let purchase = annualPurchase(
            transactionId: "unused", originalTransactionId: "unused-series", ownerId: "unused", edition: previous)
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: EditionRepositorySpy(getHandler: { id in [previous, next].first { $0.id == id } }),
            activeEditionRepository: ActiveEditionRepositorySpy(getHandler: { _ in
                ActiveEdition(festivalId: festival.id, editionId: previous.id)
            }),
            purchaseRepository: PurchaseRepositorySpy(records: [purchase.record]),
            storeRepository: stores,
            imageStorageClient: imageStorage
        )

        _ = try await subject.putActive(festivalId: festival.id, editionId: next.id, user: .headquarter(festival.id))

        #expect(await imageStorage.deletionKeys.isEmpty)
        #expect(await stores.snapshot(id: store.id)?.bannerImagePath == imagePath)
    }

    @Test("新年度に有効な広告主資格があれば店舗画像を維持する")
    func putActiveKeepsImagesForAdvertiserQualifiedInTargetEdition() async throws {
        let festival = Festival.mock(id: "festival-1")
        let previous = Edition(id: "edition-2026", festivalId: festival.id, year: 2026)
        let next = Edition(id: "edition-2027", festivalId: festival.id, year: 2027)
        let imagePath = try storeImageURL(storeId: "store-1", festivalId: festival.id, variant: .banner)
        let store = makeStore(id: "store-1", festivalId: festival.id, ownerId: "advertiser-1", banner: imagePath)
        let qualification = Sponsorship(
            id: "qualification-next",
            editionId: next.id,
            ownerId: "advertiser-1",
            name: "Advertiser",
            plan: .gold,
            grantedAt: .now
        )
        let stores = StoreRepositorySpy(store: store)
        let imageStorage = ImageStorageClientSpy()
        let purchase = annualPurchase(
            transactionId: "unused", originalTransactionId: "unused-series", ownerId: "unused", edition: previous)
        let oldPayment = PurchaseHistoryItem(
            transactionId: "purchase-old",
            productId: "sponsorship.gold.single",
            purchasedAt: Date.now.addingTimeInterval(-2 * 365 * 24 * 60 * 60),
            plan: .gold,
            festivalId: festival.id,
            editionId: previous.id
        )
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: EditionRepositorySpy(getHandler: { id in [previous, next].first { $0.id == id } }),
            activeEditionRepository: ActiveEditionRepositorySpy(getHandler: { _ in
                ActiveEdition(festivalId: festival.id, editionId: previous.id)
            }),
            sponsorshipRepository: SponsorshipRepositorySpy(sponsorships: [qualification]),
            purchaseRepository: PurchaseRepositorySpy(
                records: [purchase.record],
                advertiserHistoryItems: [oldPayment]
            ),
            storeRepository: stores,
            imageStorageClient: imageStorage
        )

        _ = try await subject.putActive(festivalId: festival.id, editionId: next.id, user: .headquarter(festival.id))

        #expect(await imageStorage.deletionKeys.isEmpty)
        #expect(await stores.snapshot(id: store.id)?.bannerImagePath == imagePath)
    }

    @Test("店舗画像パスが派生ImageObjectKeyを参照しない場合は削除しない")
    func putActiveDoesNotDeleteImageWhenStoredPathDoesNotMatchObjectKey() async throws {
        let festival = Festival.mock(id: "festival-1")
        let previous = Edition(id: "edition-2026", festivalId: festival.id, year: 2026)
        let next = Edition(id: "edition-2027", festivalId: festival.id, year: 2027)
        let imagePath = "https://cdn.example.com/festivals/another-festival/stores/store-1/banner.jpg?v=1"
        let store = makeStore(id: "store-1", festivalId: festival.id, ownerId: "advertiser-1", banner: imagePath)
        let history = PurchaseHistoryItem(
            transactionId: "purchase-old",
            productId: "sponsorship.gold.single",
            purchasedAt: Date.now.addingTimeInterval(-2 * 365 * 24 * 60 * 60),
            plan: .gold,
            festivalId: festival.id,
            editionId: previous.id
        )
        let purchase = annualPurchase(
            transactionId: "unused", originalTransactionId: "unused-series", ownerId: "unused", edition: previous)
        let stores = StoreRepositorySpy(store: store)
        let imageStorage = ImageStorageClientSpy()
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: EditionRepositorySpy(getHandler: { id in [previous, next].first { $0.id == id } }),
            activeEditionRepository: ActiveEditionRepositorySpy(getHandler: { _ in
                ActiveEdition(festivalId: festival.id, editionId: previous.id)
            }),
            purchaseRepository: PurchaseRepositorySpy(records: [purchase.record], advertiserHistoryItems: [history]),
            storeRepository: stores,
            imageStorageClient: imageStorage
        )

        _ = try await subject.putActive(festivalId: festival.id, editionId: next.id, user: .headquarter(festival.id))

        #expect(await imageStorage.deletionKeys.isEmpty)
        #expect(await stores.snapshot(id: store.id)?.bannerImagePath == imagePath)
    }

    @Test("S3削除失敗後も同じ年度切替を再実行して画像整理を完了できる")
    func putActiveRetriesImageDeletionAfterStorageFailure() async throws {
        let festival = Festival.mock(id: "festival-1")
        let previous = Edition(id: "edition-2026", festivalId: festival.id, year: 2026)
        let next = Edition(id: "edition-2027", festivalId: festival.id, year: 2027)
        let imagePath = try storeImageURL(storeId: "store-1", festivalId: festival.id, variant: .banner)
        let store = makeStore(id: "store-1", festivalId: festival.id, ownerId: "advertiser-1", banner: imagePath)
        let key = try ImageObjectKey(
            target: .init(type: .store, id: store.id, variant: .banner), festivalId: festival.id
        ).permanent
        let history = PurchaseHistoryItem(
            transactionId: "purchase-old", productId: "sponsorship.gold.single",
            purchasedAt: Date.now.addingTimeInterval(-2 * 365 * 24 * 60 * 60),
            plan: .gold, festivalId: festival.id, editionId: previous.id
        )
        let purchase = annualPurchase(
            transactionId: "unused", originalTransactionId: "unused-series", ownerId: "unused", edition: previous)
        let stores = StoreRepositorySpy(store: store)
        let imageStorage = ImageStorageClientSpy(deletionFailures: [key])
        let subject = make(
            festivalRepository: FestivalRepositorySpy(festivals: [festival]),
            editionRepository: EditionRepositorySpy(getHandler: { id in [previous, next].first { $0.id == id } }),
            activeEditionRepository: ActiveEditionRepositorySpy(getHandler: { _ in
                ActiveEdition(festivalId: festival.id, editionId: previous.id)
            }),
            sponsorshipRepository: SponsorshipRepositorySpy(),
            purchaseRepository: PurchaseRepositorySpy(records: [purchase.record], advertiserHistoryItems: [history]),
            appStoreClient: appStoreClient(for: purchase.verified),
            storeRepository: stores,
            imageStorageClient: imageStorage
        )

        await #expect(throws: Error.internalServerError("テスト用のS3削除エラー")) {
            _ = try await subject.putActive(
                festivalId: festival.id, editionId: next.id, user: .headquarter(festival.id))
        }
        #expect(await stores.snapshot(id: store.id)?.bannerImagePath == store.bannerImagePath)

        await imageStorage.setDeletionFailure(key, enabled: false)
        _ = try await subject.putActive(festivalId: festival.id, editionId: next.id, user: .headquarter(festival.id))

        #expect(await stores.snapshot(id: store.id)?.bannerImagePath == nil)
        #expect(await imageStorage.deletionKeys == [key, key])
    }

    @Test
    func query_権限不一致を401と403で分ける() async {
        let festival = Festival.mock(id: "festival-1")
        let subject = make(festivalRepository: FestivalRepositorySpy(festivals: [festival]))

        await #expect(throws: Error.unauthorized("ログインしてください。")) {
            _ = try await subject.query(festivalId: festival.id, user: .guest)
        }
        await #expect(throws: Error.forbidden("対象祭典の本部ユーザーのみ操作できます。")) {
            _ = try await subject.query(festivalId: festival.id, user: .headquarter("festival-other"))
        }
    }

    @Test("非参加町管理者はGuest相当の401、参加町管理者は従来の403となる")
    func query_地区参加状態に応じた拒否結果() async {
        var inactive = District.mock(id: "district-1", festivalId: "festival-1")
        inactive.isActive = false
        let inactiveRepository = DistrictRepositorySpy(districts: [inactive])
        let activeRepository = DistrictRepositorySpy(districts: [.mock(id: "district-1", festivalId: "festival-1")])

        await #expect(throws: Error.unauthorized("ログインしてください。")) {
            _ = try await make(districtRepository: inactiveRepository).query(
                festivalId: inactive.festivalId,
                user: .district(inactive.id)
            )
        }
        await #expect(throws: Error.forbidden("祭典本部の権限が必要です。")) {
            _ = try await make(districtRepository: activeRepository).query(
                festivalId: "festival-1",
                user: .district("district-1")
            )
        }
        #expect(await inactiveRepository.getIDs == [inactive.id])
        #expect(await activeRepository.getIDs == ["district-1"])
    }
}

private extension EditionUsecaseTest {
    func make(
        festivalRepository: FestivalRepositorySpy = .init(),
        editionRepository: EditionRepositorySpy = .init(),
        activeEditionRepository: ActiveEditionRepositorySpy = .init(),
        periodRepository: PeriodRepositorySpy = .init(),
        districtRepository: DistrictRepositoryProtocol = DistrictRepositorySpy(),
        routeRepository: RouteManagementRepositorySpy = .init(),
        pointRepository: PointManagementRepositorySpy = .init(),
        passageRepository: PassageManagementRepositorySpy = .init(),
        sponsorshipRepository: SponsorshipRepositorySpy = .init(),
        impressionRepository: ImpressionRepositorySpy = .init(),
        purchaseRepository: PurchaseRepositorySpy = .init(),
        appStoreClient: AppStoreClientSpy? = nil,
        advertisingEnvironment: AdvertisingEnvironment? = nil,
        storeRepository: StoreRepositorySpy = .init(),
        imageStorageClient: ImageStorageClientSpy = .init()
    ) -> EditionUsecase {
        withDependencies {
            $0[FestivalRepositoryKey.self] = festivalRepository
            $0[EditionRepositoryKey.self] = editionRepository
            $0[ActiveEditionRepositoryKey.self] = activeEditionRepository
            $0[PeriodRepositoryKey.self] = periodRepository
            $0[DistrictRepositoryKey.self] = districtRepository
            $0[RouteRepositoryKey.self] = routeRepository
            $0[PointRepositoryKey.self] = pointRepository
            $0[PassageRepositoryKey.self] = passageRepository
            $0[ImpressionRepositoryKey.self] = impressionRepository
            $0[SponsorshipRepositoryKey.self] = sponsorshipRepository
            $0[PurchaseRepositoryKey.self] = purchaseRepository
            if let appStoreClient { $0[AppStoreClientKey.self] = appStoreClient }
            if let advertisingEnvironment { $0[AdvertisingEnvironmentKey.self] = advertisingEnvironment }
            $0[StoreRepositoryKey.self] = storeRepository
            $0[ImageStorageClientKey.self] = imageStorageClient
        } operation: {
            EditionUsecase()
        }
    }

    func makeStore(
        id: Store.ID,
        festivalId: Festival.ID,
        ownerId: String,
        banner: String? = nil,
        interstitial: String? = nil
    ) -> Store {
        Store(
            id: id,
            festivalId: festivalId,
            ownerId: ownerId,
            purchaseAccountToken: UUID(),
            name: id,
            businessHours: "",
            bannerImagePath: banner,
            interstitialImagePath: interstitial
        )
    }

    func storeImageURL(
        storeId: Store.ID,
        festivalId: Festival.ID,
        variant: ImageUploadTarget.Variant
    ) throws -> String {
        let key = try ImageObjectKey(
            target: .init(type: .store, id: storeId, variant: variant),
            festivalId: festivalId
        ).permanent
        return "https://cdn.example.com/\(key)?v=1"
    }

    func annualPurchase(
        transactionId: String,
        originalTransactionId: String,
        ownerId: String,
        edition: Edition,
        expiresAt: Date = Date.now.addingTimeInterval(60 * 24 * 60 * 60)
    ) -> (record: PurchaseRecord, verified: VerifiedPurchase, sponsorship: Sponsorship) {
        let purchasedAt = expiresAt.addingTimeInterval(-365 * 24 * 60 * 60)
        let token = UUID()
        let productId = "sponsorship.platinum.annual"
        let record = PurchaseRecord(
            transactionId: transactionId,
            originalTransactionId: originalTransactionId,
            ownerId: ownerId,
            appAccountToken: token,
            festivalId: edition.festivalId,
            editionId: edition.id,
            productId: productId,
            plan: .platinum,
            purchasedAt: purchasedAt,
            expiresAt: expiresAt,
            environment: "Sandbox"
        )
        let verified = VerifiedPurchase(
            transactionId: transactionId,
            originalTransactionId: originalTransactionId,
            appAccountToken: token,
            productId: productId,
            purchasedAt: purchasedAt,
            expiresAt: expiresAt,
            environment: "Sandbox",
            revocationDate: nil,
            isConsumable: false
        )
        let sponsorship = Sponsorship(
            id: "qualification-\(ownerId)",
            editionId: edition.id,
            ownerId: ownerId,
            name: ownerId,
            plan: .platinum,
            grantedAt: purchasedAt,
            sourceTransactionIds: [transactionId]
        )
        return (record, verified, sponsorship)
    }

    func appStoreClient(for purchase: VerifiedPurchase) -> AppStoreClientSpy {
        AppStoreClientSpy(
            purchase: purchase,
            notification: .init(notificationUUID: nil, type: .other, signedDate: .now, purchase: nil)
        )
    }

    func period(
        id: Period.ID,
        edition: Edition,
        storedEditionId: Edition.ID? = nil,
        date: SimpleDate = .init(year: 2026, month: 2, day: 22),
        start: SimpleTime = .init(hour: 9, minute: 0)
    ) -> Period {
        Period(
            id: id,
            editionId: storedEditionId ?? edition.id,
            date: date,
            start: start,
            end: .init(hour: 18, minute: 0)
        )
    }
}
