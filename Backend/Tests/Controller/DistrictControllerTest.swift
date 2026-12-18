import Dependencies
import Shared
import Testing
@testable import Backend

struct DistrictControllerTest {
    @Test
    func get_正常() async throws {
        let expected = DistrictPack.mock(district: .mock(id: "district-1", festivalId: "festival-1"))
        var lastCalledId: String?
        let mock = DistrictUsecaseMock(getHandler: { id in
            lastCalledId = id
            return expected
        })
        let subject = make(usecase: mock)

        let request = Application.Request.make(
            method: .get, path: "/districts/district-1", parameters: ["districtId": "district-1"])
        let response = try await subject.get(request, next: next)
        let actual = try DistrictPack.from(response.body)

        #expect(response.statusCode == 200)
        #expect(response.headers["Cache-Control"] == "private, max-age=43200")
        #expect(actual == expected)
        #expect(lastCalledId == "district-1")
    }

    @Test
    func query_正常() async throws {
        let expected = [District.mock(id: "district-1", festivalId: "festival-1")]
        var lastCalledFestivalId: String?
        var lastCalledUser: UserRole?
        let mock = DistrictUsecaseMock(queryHandler: { festivalId, user in
            lastCalledFestivalId = festivalId
            lastCalledUser = user
            return expected
        })
        let subject = make(usecase: mock)

        let request = Application.Request.make(
            method: .get, path: "/festivals/festival-1/districts", parameters: ["festivalId": "festival-1"])
        let response = try await subject.query(request, next: next)
        let actual = try [District].from(response.body)

        #expect(response.statusCode == 200)
        #expect(response.headers["Cache-Control"] == "private, max-age=3600")
        #expect(response.headers["Vary"] == "Authorization")
        #expect(actual == expected)
        #expect(lastCalledFestivalId == "festival-1")
        #expect(lastCalledUser == .guest)
    }

    @Test
    func post_正常() async throws {
        let expected = DistrictPack.mock(district: .mock(id: "district-1", festivalId: "festival-1"))
        var lastCalledHeadquarterId: String?
        var lastCalledName: String?
        var lastCalledEmail: String?
        var lastCalledUser: UserRole?

        let mock = DistrictUsecaseMock(
            postHandler: { user, headquarterId, newDistrictName, email in
                lastCalledUser = user
                lastCalledHeadquarterId = headquarterId
                lastCalledName = newDistrictName
                lastCalledEmail = email
                return expected
            }
        )
        let subject = make(usecase: mock)

        let body = DistrictCreateForm(name: "new-district", email: "district@example.com")
        let request = Application.Request.make(
            method: .post,
            path: "/festivals/festival-1/districts",
            parameters: ["festivalId": "festival-1"],
            body: try body.toString()
        )

        let response = try await subject.post(request, next: next)
        let actual = try DistrictPack.from(response.body)

        #expect(response.statusCode == 200)
        #expect(actual == expected)
        #expect(lastCalledUser == .guest)
        #expect(lastCalledHeadquarterId == "festival-1")
        #expect(lastCalledName == "new-district")
        #expect(lastCalledEmail == "district@example.com")
        #expect(mock.postCallCount == 1)
    }

    @Test
    func postReissue_正常() async throws {
        let expected = DistrictPack.mock(district: .mock(id: "district-1", festivalId: "festival-1"))
        var lastCalledDistrictId: String?
        var lastCalledEmail: String?
        var lastCalledUser: UserRole?

        let mock = DistrictUsecaseMock(
            postReissueHandler: { user, districtId, email in
                lastCalledUser = user
                lastCalledDistrictId = districtId
                lastCalledEmail = email
                return expected
            }
        )
        let subject = make(usecase: mock)

        let body = DistrictReissueForm(email: "new@example.com")
        let request = Application.Request.make(
            method: .post,
            path: "/districts/district-1/reissue",
            parameters: ["districtId": "district-1"],
            body: try body.toString()
        )

        let response = try await subject.postReissue(request, next: next)
        let actual = try DistrictPack.from(response.body)

        #expect(response.statusCode == 200)
        #expect(actual == expected)
        #expect(lastCalledUser == .guest)
        #expect(lastCalledDistrictId == "district-1")
        #expect(lastCalledEmail == "new@example.com")
        #expect(mock.postReissueCallCount == 1)
    }

    @Test
    func put_正常() async throws {
        let pack = DistrictPack.mock(district: .mock(id: "district-1", festivalId: "festival-1"))
        var lastCalledId: String?
        var lastCalledUser: UserRole?
        let mock = DistrictUsecaseMock(putPackHandler: { id, item, user in
            lastCalledId = id
            lastCalledUser = user
            return item
        })
        let subject = make(usecase: mock)

        var request = Application.Request.make(
            method: .put,
            path: "/districts/district-1",
            parameters: ["districtId": "district-1"],
            body: try pack.toString()
        )
        request.user = .district("district-1")

        let response = try await subject.put(request, next: next)
        let actual = try DistrictPack.from(response.body)

        #expect(response.statusCode == 200)
        #expect(actual == pack)
        #expect(lastCalledId == "district-1")
        #expect(lastCalledUser == .district("district-1"))
    }

    @Test
    func updateDistrict_正常() async throws {
        let district = District.mock(id: "district-1", festivalId: "festival-1")
        var lastCalledId: String?
        var lastCalledDistrict: District?
        let mock = DistrictUsecaseMock(putDistrictHandler: { id, item, _ in
            lastCalledId = id
            lastCalledDistrict = item
            return item
        })
        let subject = make(usecase: mock)

        let request = Application.Request.make(
            method: .put,
            path: "/districts/district-1/core",
            parameters: ["districtId": "district-1"],
            body: try district.toString()
        )

        let response = try await subject.updateDistrict(request, next: next)
        let actual = try District.from(response.body)

        #expect(response.statusCode == 200)
        #expect(actual == district)
        #expect(lastCalledId == "district-1")
        #expect(lastCalledDistrict == district)
    }

    @Test
    func get_異常_ユースケースエラー透過() async {
        let mock = DistrictUsecaseMock(getHandler: { _ in throw TestError.intentional })
        let subject = make(usecase: mock)
        let request = Application.Request.make(
            method: .get, path: "/districts/district-1", parameters: ["districtId": "district-1"])

        await #expect(throws: TestError.intentional) {
            _ = try await subject.get(request, next: next)
        }
    }
}

private extension DistrictControllerTest {
    var next: Handler {
        { _ in throw TestError.intentional }
    }

    func make(usecase: DistrictUsecaseMock = .init()) -> DistrictController {
        withDependencies {
            $0[DistrictUsecaseKey.self] = usecase
        } operation: {
            DistrictController()
        }
    }
}
