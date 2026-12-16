import Dependencies
import Foundation
import Shared
import Testing
@testable import Backend

struct StoreUsecaseTest {
    @Test("店舗作成 API は住所と座標のnullを受け入れ、所有店舗APIから読み戻せる")
    func createEndpointRoundTripsMissingLocation() async throws {
        let repository = StoreRepositorySpy()
        let festival = Festival(
            id: "festival-1",
            name: "Festival",
            subname: "",
            base: Coordinate(latitude: 35, longitude: 139)
        )
        let festivalRepository = FestivalRepositorySpy(festivals: [festival])
        let requestBody = #"{"name":"Cafe","address":null,"coordinate":null,"businessHours":""}"#

        let (response, ownedStoresResponse) = await withDependencies {
            $0[StoreControllerKey.self] = StoreController()
            $0[StoreUsecaseKey.self] = StoreUsecase()
            $0[StoreRepositoryKey.self] = repository
            $0[FestivalRepositoryKey.self] = festivalRepository
            $0[AdvertisingEnvironmentKey.self] = AdvertisingEnvironment(environment: [:])
        } operation: {
            let app = Application { StoreRouter() }
            var request = Application.Request.make(
                method: .post,
                path: "/festivals/festival-1/stores",
                body: requestBody
            )
            request.user = .advertiser("owner-1")
            let createdResponse = await app.handle(request)

            var ownedRequest = Application.Request.make(
                method: .get,
                path: "/advertisers/me/stores"
            )
            ownedRequest.user = .advertiser("owner-1")
            let ownedStoresResponse = await app.handle(ownedRequest)
            return (createdResponse, ownedStoresResponse)
        }

        #expect(response.statusCode == 200)
        let responseObject = try #require(
            JSONSerialization.jsonObject(with: Data(response.body.utf8)) as? [String: Any])
        #expect(responseObject["address"] is NSNull)
        #expect(responseObject["coordinate"] is NSNull)

        let responseStore = try decodeStoreResponse(response.body)
        #expect(responseStore.address == nil)
        #expect(responseStore.coordinate == nil)
        #expect(ownedStoresResponse.statusCode == 200)
        let ownedStores = try decodeStoresResponse(ownedStoresResponse.body)
        #expect(ownedStores.count == 1)
        #expect(ownedStores.first?.id == responseStore.id)
        #expect(ownedStores.first?.address == nil)
        #expect(ownedStores.first?.coordinate == nil)
        let storedStore = try #require(await repository.snapshot())
        #expect(storedStore.id == responseStore.id)
        #expect(storedStore.address == nil)
        #expect(storedStore.coordinate == nil)
    }

    @Test("店舗作成 API の通常エラーは Shared ErrorResponse 形式で返す")
    func createEndpointReturnsSharedErrorResponse() async throws {
        let repository = StoreRepositorySpy()
        let festivalRepository = FestivalRepositorySpy()
        let response = await withDependencies {
            $0[StoreControllerKey.self] = StoreController()
            $0[StoreUsecaseKey.self] = StoreUsecase()
            $0[StoreRepositoryKey.self] = repository
            $0[FestivalRepositoryKey.self] = festivalRepository
            $0[AdvertisingEnvironmentKey.self] = AdvertisingEnvironment(environment: [:])
        } operation: {
            let app = Application { StoreRouter() }
            var request = Application.Request.make(
                method: .post,
                path: "/festivals/missing-festival/stores",
                body: #"{"name":"Cafe","address":null,"coordinate":null,"businessHours":""}"#
            )
            request.user = .advertiser("owner-1")
            return await app.handle(request)
        }

        #expect(response.statusCode == 404)
        #expect(response.headers["Content-Type"] == "application/json")
        let error = try JSONDecoder().decode(ErrorResponse.self, from: Data(response.body.utf8))
        #expect(error.message == "指定された祭典が見つかりません。")
        #expect(error.localizedDescription == "指定された祭典が見つかりません。")
        #expect(await repository.snapshot() == nil)
    }

    @Test("店舗更新 API は欠落した住所・座標をnilとして保存して返す")
    func updateEndpointClearsMissingLocation() async throws {
        let existing = Store(
            id: "store-1",
            festivalId: "festival-1",
            ownerId: "owner-1",
            purchaseAccountToken: UUID.fixture("00000000-0000-0000-0000-000000000001"),
            name: "Cafe",
            address: "Address",
            coordinate: Coordinate(latitude: 35, longitude: 139),
            businessHours: ""
        )
        let repository = StoreRepositorySpy(store: existing)
        var requestObject = try #require(
            JSONSerialization.jsonObject(with: Data(existing.toString().utf8)) as? [String: Any])
        requestObject.removeValue(forKey: "address")
        requestObject.removeValue(forKey: "coordinate")
        requestObject["createdAt"] = existing.createdAt.timeIntervalSince1970 + 1
        let requestData = try JSONSerialization.data(withJSONObject: requestObject)
        let requestBody = try #require(String(data: requestData, encoding: .utf8))

        let response = await withDependencies {
            $0[StoreControllerKey.self] = StoreController()
            $0[StoreUsecaseKey.self] = StoreUsecase()
            $0[StoreRepositoryKey.self] = repository
            $0[AdvertisingEnvironmentKey.self] = AdvertisingEnvironment(environment: [:])
            $0[ImageStorageClientKey.self] = ImageStorageClientSpy()
        } operation: {
            let app = Application { StoreRouter() }
            var request = Application.Request.make(
                method: .put,
                path: "/stores/store-1",
                body: requestBody
            )
            request.user = .advertiser("owner-1")
            return await app.handle(request)
        }

        #expect(response.statusCode == 200)
        let responseObject = try #require(
            JSONSerialization.jsonObject(with: Data(response.body.utf8)) as? [String: Any])
        #expect(responseObject["address"] is NSNull)
        #expect(responseObject["coordinate"] is NSNull)

        let responseStore = try decodeStoreResponse(response.body)
        #expect(responseStore.address == nil)
        #expect(responseStore.coordinate == nil)
        #expect(abs(responseStore.createdAt.timeIntervalSince(existing.createdAt)) < 0.000_001)
        let storedStore = try #require(await repository.snapshot())
        #expect(storedStore.id == responseStore.id)
        #expect(storedStore.address == nil)
        #expect(storedStore.coordinate == nil)
        #expect(storedStore.createdAt == existing.createdAt)
    }

    @Test("広告主以外のユーザーは所有店舗一覧を取得できない")
    func nonAdvertisersCannotAccessStoreOperations() async {
        let repository = StoreRepositorySpy()
        let districts = DistrictRepositorySpy()
        for user in [UserRole.guest, .district("district-1")] {
            do {
                _ = try await withDependencies {
                    $0[StoreRepositoryKey.self] = repository
                    $0[DistrictRepositoryKey.self] = districts
                } operation: {
                    try await StoreUsecase().storesOwned(by: user)
                }
                Issue.record("非広告主が所有店舗を取得できた")
            } catch {
                #expect((error as? Application.Error)?.localizedDescription == "広告主としてログインしてください。")
            }
        }
    }

    @Test("非参加町管理者はGuest相当の401、参加町管理者は従来の403となる")
    func inactiveDistrictMatchesGuestForAdvertiserReads() async {
        var inactive = District.mock(id: "district-1", festivalId: "festival-1")
        inactive.isActive = false
        let inactiveDistricts = DistrictRepositorySpy(districts: [inactive])
        let activeDistricts = DistrictRepositorySpy(districts: [.mock(id: "district-1", festivalId: "festival-1")])

        await #expect(throws: Error.unauthorized("広告主としてログインしてください。")) {
            try await withDependencies {
                $0[StoreRepositoryKey.self] = StoreRepositorySpy()
                $0[DistrictRepositoryKey.self] = inactiveDistricts
            } operation: {
                _ = try await StoreUsecase().storesOwned(by: .district(inactive.id))
            }
        }
        await #expect(throws: Error.forbidden("広告主としてログインしてください。")) {
            try await withDependencies {
                $0[StoreRepositoryKey.self] = StoreRepositorySpy()
                $0[DistrictRepositoryKey.self] = activeDistricts
            } operation: {
                _ = try await StoreUsecase().storesOwned(by: .district("district-1"))
            }
        }
    }

    @Test("登録フォームの入力は前後空白を除去して保存し、広告主IDはログイン情報から決定する")
    func createsSanitizedStore() async throws {
        let repository = StoreRepositorySpy()
        let festival = Festival(
            id: "festival-1", name: "Festival", subname: "",
            base: Coordinate(latitude: 35, longitude: 139)
        )
        let created = try await withDependencies {
            $0[StoreRepositoryKey.self] = repository
            $0[FestivalRepositoryKey.self] = FestivalRepositorySpy(festivals: [festival])
            $0[AdvertisingEnvironmentKey.self] = AdvertisingEnvironment(environment: [:])
        } operation: {
            try await StoreUsecase().create(
                festivalId: festival.id,
                request: StoreCreateRequest(
                    name: "  Cafe  ", address: nil, businessHours: "  9-17  ", description: "  "
                ),
                user: .advertiser("owner-1")
            )
        }

        #expect(created.name == "Cafe")
        #expect(created.ownerId == "owner-1")
        #expect(created.address == nil)
        #expect(created.description == nil)
        #expect(created.businessHours == "9-17")
        #expect(await repository.snapshot()?.id == created.id)
    }

    @Test("店舗名が空白だけの場合はRepoへ新規保存せず入力エラーを返す")
    func invalidStoreNameIsRejectedBeforePersisting() async {
        let repo = StoreRepositorySpy()
        do {
            try await withDependencies {
                $0[StoreRepositoryKey.self] = repo
            } operation: {
                _ = try await StoreUsecase().create(
                    festivalId: "festival-1",
                    request: StoreCreateRequest(name: "  ", businessHours: ""),
                    user: .advertiser("owner-1")
                )
            }
            Issue.record("空の店舗名が保存された")
        } catch {
            #expect((error as? Application.Error)?.localizedDescription == "店舗情報が不正です。")
        }
        #expect(await repo.snapshot() == nil)
    }

    @Test("広告主あたりの店舗数上限を超える新規作成を拒否する")
    func maximumStoreCountIsEnforced() async {
        let existing = Store(
            id: "store-existing",
            festivalId: "festival-1",
            ownerId: "owner-1",
            purchaseAccountToken: UUID(),
            name: "Existing",
            businessHours: ""
        )
        let repo = StoreRepositorySpy(store: existing)
        let festival = Festival(
            id: "festival-1", name: "Festival", subname: "",
            base: Coordinate(latitude: 35, longitude: 139)
        )
        do {
            try await withDependencies {
                $0[StoreRepositoryKey.self] = repo
                $0[FestivalRepositoryKey.self] = FestivalRepositorySpy(festivals: [festival])
                $0[AdvertisingEnvironmentKey.self] = AdvertisingEnvironment(environment: [
                    "ADVERTISEMENT_MAX_STORES_PER_OWNER": "1"
                ])
            } operation: {
                _ = try await StoreUsecase().create(
                    festivalId: "festival-1",
                    request: StoreCreateRequest(name: "New", businessHours: "10-18"),
                    user: .advertiser("owner-1")
                )
            }
            Issue.record("上限超過の店舗登録が許可された")
        } catch {
            #expect((error as? Application.Error)?.localizedDescription == "登録できる店舗数の上限に達しています。")
        }
        #expect(await repo.snapshot()?.id == existing.id)
    }

    @Test("店舗更新URLと送信した店舗IDが異なる場合はデータを更新しない")
    func putRejectsMismatchedStoreID() async {
        let stored = Store(
            id: "store-1", festivalId: "festival-1", ownerId: "owner-1",
            purchaseAccountToken: UUID(), name: "Cafe", businessHours: ""
        )
        let repo = StoreRepositorySpy(store: stored)
        do {
            try await withDependencies {
                $0[StoreRepositoryKey.self] = repo
            } operation: {
                _ = try await StoreUsecase().put(
                    id: "other-store", request: stored, user: .advertiser("owner-1")
                )
            }
            Issue.record("URLとデータの店舗ID不一致が受け入れられた")
        } catch {
            #expect((error as? Application.Error)?.localizedDescription == "URLの店舗IDと送信データの店舗IDが一致しません。")
        }
        #expect(await repo.snapshot()?.id == stored.id)
    }

    @Test("本人の店舗は直接取得でき、他人の店舗IDは存在を漏らさない")
    func getStoreChecksAuthenticatedOwner() async throws {
        let stored = Store(
            id: "store-1", festivalId: "festival-1", ownerId: "owner-1",
            purchaseAccountToken: UUID(), name: "Cafe", businessHours: ""
        )
        let repository = StoreRepositorySpy(store: stored)
        let actual = try await withDependencies {
            $0[StoreRepositoryKey.self] = repository
        } operation: {
            try await StoreUsecase().get(id: stored.id, user: .advertiser(stored.ownerId))
        }
        #expect(actual == stored)

        await #expect(throws: Error.notFound("指定された店舗が見つかりません。")) {
            try await withDependencies {
                $0[StoreRepositoryKey.self] = repository
            } operation: {
                try await StoreUsecase().get(id: stored.id, user: .advertiser("other-owner"))
            }
        }
    }

    @Test("管理される店舗所有者情報を改ざんした更新リクエストは拒否する")
    func putRejectsServerOwnedFieldTampering() async {
        let original = Store(
            id: "store-1", festivalId: "festival-1", ownerId: "owner-1",
            purchaseAccountToken: UUID(), name: "Cafe", businessHours: ""
        )
        let altered = Store(
            id: original.id, festivalId: original.festivalId, ownerId: "other-owner",
            purchaseAccountToken: original.purchaseAccountToken,
            name: "Cafe", businessHours: ""
        )
        let repository = StoreRepositorySpy(store: original)
        await #expect(throws: Error.badRequest("サーバー管理項目は変更できません。")) {
            try await withDependencies {
                $0[StoreRepositoryKey.self] = repository
            } operation: {
                try await StoreUsecase().put(
                    id: original.id, request: altered, user: .advertiser(original.ownerId)
                )
            }
        }
        #expect(await repository.snapshot() == original)
    }

    @Test("掲載停止中の店舗は画像の差し替えを拒否する")
    func suspendedStoreCannotReplaceImages() async {
        let original = Store(
            id: "store-1", festivalId: "festival-1", ownerId: "owner-1",
            purchaseAccountToken: UUID(), name: "Cafe", businessHours: "",
            bannerImagePath: "old.jpg", moderationStatus: .suspended
        )
        let changed = Store(
            id: original.id, festivalId: original.festivalId, ownerId: original.ownerId,
            purchaseAccountToken: original.purchaseAccountToken,
            name: original.name, businessHours: original.businessHours,
            bannerImagePath: "new.jpg", moderationStatus: .suspended
        )
        let repository = StoreRepositorySpy(store: original)
        await #expect(throws: Error.forbidden("掲載停止中は広告画像を変更できません。")) {
            try await withDependencies {
                $0[StoreRepositoryKey.self] = repository
            } operation: {
                try await StoreUsecase().put(
                    id: original.id, request: changed, user: .advertiser(original.ownerId)
                )
            }
        }
        #expect(await repository.snapshot() == original)
    }

    @Test("有効Platinumの一時停止店舗は公開対象のまま広告画像だけを非公開とする")
    func publicPlatinumStoresRedactImagesWhilePaused() async throws {
        let pausedPlatinumStore = Store(
            id: "store-1", festivalId: "festival-1", ownerId: "owner-1",
            purchaseAccountToken: UUID(), name: "Cafe", businessHours: "",
            bannerImagePath: "banner.jpg", ownerPaused: true
        )
        let result = try await withDependencies {
            $0[StoreRepositoryKey.self] = StoreRepositorySpy(store: pausedPlatinumStore)
            $0[ActiveEditionRepositoryKey.self] = ActiveEditionRepositorySpy(getHandler: { _ in
                ActiveEdition(festivalId: pausedPlatinumStore.festivalId, editionId: "edition-1")
            })
            $0[EditionRepositoryKey.self] = EditionRepositorySpy(getHandler: { _ in
                Edition(id: "edition-1", festivalId: pausedPlatinumStore.festivalId, year: 2026)
            })
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: [
                Sponsorship(
                    id: "sponsor-1", editionId: "edition-1", ownerId: pausedPlatinumStore.ownerId,
                    name: "Sponsor", plan: .platinum, grantedAt: .now
                )
            ])
        } operation: {
            try await StoreUsecase().publicStores(in: pausedPlatinumStore.festivalId)
        }

        #expect(result.count == 1)
        #expect(result.first?.id == pausedPlatinumStore.id)
        #expect(result.first?.bannerImagePath == nil)
    }

    @Test("公開は当年度のGold・Platinum資格と同一祭典の所有店舗に限る")
    func publicStoresRequireCurrentSponsorshipAndFestivalOwnership() async throws {
        let goldStore = Store(
            id: "gold-store", festivalId: "festival-1", ownerId: "gold-owner",
            purchaseAccountToken: UUID(), name: "Gold", businessHours: "",
            bannerImagePath: "https://cdn.example/gold-banner.jpg",
            interstitialImagePath: "https://cdn.example/gold-interstitial.jpg"
        )
        let platinumStore = Store(
            id: "platinum-store", festivalId: "festival-1", ownerId: "platinum-owner",
            purchaseAccountToken: UUID(), name: "Platinum", businessHours: "",
            bannerImagePath: "https://cdn.example/platinum-banner.jpg"
        )
        let unqualifiedStore = Store(
            id: "unqualified-store", festivalId: "festival-1", ownerId: "unqualified-owner",
            purchaseAccountToken: UUID(), name: "Unqualified", businessHours: ""
        )
        let revokedStore = Store(
            id: "revoked-store", festivalId: "festival-1", ownerId: "revoked-owner",
            purchaseAccountToken: UUID(), name: "Revoked", businessHours: ""
        )
        let otherFestivalStore = Store(
            id: "other-festival-store", festivalId: "festival-2", ownerId: "platinum-owner",
            purchaseAccountToken: UUID(), name: "Other Festival", businessHours: "",
            bannerImagePath: "https://cdn.example/other-festival-banner.jpg"
        )
        let active = ActiveEditionRepositorySpy(getHandler: { _ in
            ActiveEdition(festivalId: "festival-1", editionId: "edition-1")
        })
        let edition = EditionRepositorySpy(getHandler: { _ in
            Edition(id: "edition-1", festivalId: "festival-1", year: 2026)
        })
        let result = try await withDependencies {
            $0[StoreRepositoryKey.self] = StoreRepositorySpy(stores: [
                goldStore, platinumStore, unqualifiedStore, revokedStore, otherFestivalStore
            ])
            $0[ActiveEditionRepositoryKey.self] = active
            $0[EditionRepositoryKey.self] = edition
            $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy(sponsorships: [
                Sponsorship(
                    id: "gold", editionId: "edition-1", ownerId: "gold-owner", name: "Gold", plan: .gold,
                    grantedAt: .now),
                Sponsorship(
                    id: "platinum", editionId: "edition-1", ownerId: "platinum-owner", name: "Platinum",
                    plan: .platinum, grantedAt: .now),
                Sponsorship(
                    id: "silver", editionId: "edition-1", ownerId: "unqualified-owner", name: "Silver", plan: .silver,
                    grantedAt: .now),
                Sponsorship(
                    id: "revoked", editionId: "edition-1", ownerId: "revoked-owner", name: "Revoked", plan: .platinum,
                    grantedAt: .now, revokedAt: .now),
                Sponsorship(
                    id: "old", editionId: "edition-old", ownerId: "unqualified-owner", name: "Old", plan: .gold,
                    grantedAt: .now)
            ])
        } operation: {
            try await StoreUsecase().publicStores(in: "festival-1")
        }

        #expect(Set(result.map(\.id)) == ["gold-store", "platinum-store"])
        #expect(!result.contains { $0.id == otherFestivalStore.id })
        #expect(result.first(where: { $0.id == "gold-store" })?.bannerImagePath == nil)
        #expect(result.first(where: { $0.id == "gold-store" })?.interstitialImagePath == nil)
        #expect(result.first(where: { $0.id == "platinum-store" })?.bannerImagePath == platinumStore.bannerImagePath)
    }

    private func decodeStoreResponse(_ body: String) throws -> Store {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(Store.self, from: Data(body.utf8))
    }

    private func decodeStoresResponse(_ body: String) throws -> [Store] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode([Store].self, from: Data(body.utf8))
    }
}
