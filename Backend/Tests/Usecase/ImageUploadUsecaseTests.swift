import Foundation
import Dependencies
import Shared
import Testing
@testable import Backend

struct ImageUploadUsecaseTests {
    @Test("guestは3種すべての画像署名URLを取得できず401を返す")
    func rejectsGuestWithUnauthorizedBeforeLookingUpTargets() async {
        let images = ImageStorageClientSpy()
        let requests = [
            request(type: .store, id: "store-1", variant: .banner),
            request(type: .festival, id: "festival-1", variant: .light),
            request(type: .district, id: "district-1", variant: .dark)
        ]

        for request in requests {
            do {
                try await withDependencies {
                    $0[ImageStorageClientKey.self] = images
                } operation: {
                    try await ImageUploadUsecase().issue(request, user: .guest)
                }
                Issue.record("guestの署名URL発行が成功しました。")
            } catch let error as Application.Error {
                #expect(error.statusCode == 401)
            } catch {
                Issue.record("予期しないエラー: \(error)")
            }
        }

        #expect(await images.presignKeys.isEmpty)
    }

    @Test("Festival本部本人だけがFestivalの署名URLを取得できる")
    func issuesFestivalUploadURLForOwningHeadquarter() async throws {
        let festival = Festival(
            id: "festival-1",
            name: "Festival",
            subname: "Headquarters",
            base: Coordinate(latitude: 35, longitude: 139)
        )
        let festivals = FestivalRepositorySpy(festivals: [festival])
        let districts = DistrictRepositorySpy()
        let images = ImageStorageClientSpy()
        let request = request(type: .festival, id: festival.id, variant: .light)

        let response = try await withDependencies {
            $0[FestivalRepositoryKey.self] = festivals
            $0[DistrictRepositoryKey.self] = districts
            $0[ImageStorageClientKey.self] = images
        } operation: {
            try await ImageUploadUsecase().issue(request, user: .headquarter(festival.id))
        }

        #expect(response.path == "temporary/festivals/festival-1/light.jpg")
        #expect(response.url == "https://s3.example.test/upload")
        #expect(await images.presignKeys == [response.path])
    }

    @Test("District本人だけがDistrictの署名URLを取得できる")
    func issuesDistrictUploadURLForOwningDistrict() async throws {
        let district = District(id: "district-1", name: "District", festivalId: "festival-1")
        let festivals = FestivalRepositorySpy()
        let districts = DistrictRepositorySpy(districts: [district])
        let images = ImageStorageClientSpy()
        let request = request(type: .district, id: district.id, variant: .dark)

        let response = try await withDependencies {
            $0[FestivalRepositoryKey.self] = festivals
            $0[DistrictRepositoryKey.self] = districts
            $0[ImageStorageClientKey.self] = images
        } operation: {
            try await ImageUploadUsecase().issue(request, user: .district(district.id))
        }

        #expect(response.path == "temporary/festivals/festival-1/districts/district-1/dark.jpg")
        #expect(await images.presignKeys == [response.path])
    }

    @Test("非参加町管理者にはDistrict画像の署名URLを発行しない")
    func rejectsDistrictUploadForInactiveDistrict() async {
        var district = District(id: "district-1", name: "District", festivalId: "festival-1")
        district.isActive = false
        let districts = DistrictRepositorySpy(districts: [district])
        let images = ImageStorageClientSpy()

        await #expect(throws: Error.unauthorized("ログインしてください。")) {
            try await withDependencies {
                $0[DistrictRepositoryKey.self] = districts
                $0[ImageStorageClientKey.self] = images
            } operation: {
                _ = try await ImageUploadUsecase().issue(
                    request(type: .district, id: district.id, variant: .dark),
                    user: .district(district.id)
                )
            }
        }

        #expect(await images.presignKeys.isEmpty)
        #expect(await districts.getIDs == [district.id])
    }

    @Test("guest・別アカウント・別Role・不存在・Store・不正variant・MIMEでは署名しない")
    func rejectsUnauthorizedOrInvalidUploadURLRequestsBeforePresigning() async {
        let festival = Festival(
            id: "festival-1",
            name: "Festival",
            subname: "Headquarters",
            base: Coordinate(latitude: 35, longitude: 139)
        )
        let district = District(id: "district-1", name: "District", festivalId: festival.id)
        let festivalRepository = FestivalRepositorySpy(festivals: [festival])
        let districtRepository = DistrictRepositorySpy(districts: [district])
        let cases: [(ImageUploadURLRequest, UserRole)] = [
            (request(type: .festival, id: festival.id, variant: .light), .guest),
            (request(type: .festival, id: festival.id, variant: .light), .headquarter("another-festival")),
            (request(type: .district, id: district.id, variant: .light), .headquarter(festival.id)),
            (request(type: .district, id: district.id, variant: .light), .district("another-district")),
            (request(type: .festival, id: "missing-festival", variant: .light), .headquarter("missing-festival")),
            (request(type: .district, id: "missing-district", variant: .light), .district("missing-district")),
            (request(type: .store, id: "store-1", variant: .banner), .guest),
            (request(type: .festival, id: festival.id, variant: .banner), .headquarter(festival.id)),
            (request(type: .district, id: district.id, variant: .banner), .district(district.id)),
            (
                .init(target: .init(type: .festival, id: festival.id, variant: .light), contentType: "image/png"),
                .headquarter(festival.id)
            )
        ]

        for (request, user) in cases {
            let images = ImageStorageClientSpy()
            await #expect(throws: Error.self) {
                try await withDependencies {
                    $0[FestivalRepositoryKey.self] = festivalRepository
                    $0[DistrictRepositoryKey.self] = districtRepository
                    $0[ImageStorageClientKey.self] = images
                } operation: {
                    try await ImageUploadUsecase().issue(request, user: user)
                }
            }
            #expect(await images.presignKeys.isEmpty)
        }
    }

    @Test("Store画像は所有者を確認し祭典配下の一時キーを発行する")
    func issuesStoreUploadURLWithinFestivalPrefix() async throws {
        let store = Store(
            id: "store-1",
            festivalId: "festival-1",
            ownerId: "advertiser-1",
            purchaseAccountToken: UUID(),
            name: "Store",
            address: nil,
            coordinate: nil,
            businessHours: "",
            description: nil
        )
        let stores = StoreRepositorySpy(store: store)
        let images = ImageStorageClientSpy()
        let response = try await withDependencies {
            $0[StoreRepositoryKey.self] = stores
            $0[ImageStorageClientKey.self] = images
        } operation: {
            try await ImageUploadUsecase().issue(
                request(type: .store, id: store.id, variant: .banner),
                user: .advertiser("advertiser-1")
            )
        }

        #expect(response.path == "temporary/festivals/festival-1/stores/store-1/banner.jpg")
        #expect(await images.presignKeys == [response.path])
    }
}

private extension ImageUploadUsecaseTests {
    func request(
        type: ImageUploadTarget.Kind,
        id: String,
        variant: ImageUploadTarget.Variant
    ) -> ImageUploadURLRequest {
        .init(target: .init(type: type, id: id, variant: variant), contentType: "image/jpeg")
    }
}
