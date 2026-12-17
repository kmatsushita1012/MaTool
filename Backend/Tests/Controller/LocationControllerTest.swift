import Foundation
import Dependencies
import Shared
import Testing
@testable import Backend

struct LocationControllerTest {
    @Test
    func get_正常() async throws {
        let location = FloatLocation.mock(id: "loc-1", districtId: "district-1")
        var lastCalledDistrictId: String?
        let mock = LocationUsecaseMock(getHandler: { districtId, _, _ in
            lastCalledDistrictId = districtId
            return LocationVisibilityResult(value: location, nextVisibilityTransition: nil)
        })
        let subject = make(usecase: mock)

        let request = Application.Request.make(
            method: .get, path: "/districts/district-1/locations", parameters: ["districtId": "district-1"])
        let response = try await subject.get(request, next: next)
        let actual = try FloatLocation?.from(response.body)

        #expect(response.statusCode == 200)
        #expect(response.headers["Cache-Control"] == "private, max-age=60")
        #expect(response.headers["Vary"] == "Authorization")
        #expect(actual == location)
        #expect(lastCalledDistrictId == "district-1")
    }

    @Test
    func query_正常() async throws {
        let expected = [FloatLocation.mock(id: "loc-1", districtId: "district-1")]
        var lastCalledFestivalId: String?
        let mock = LocationUsecaseMock(queryHandler: { festivalId, _, _ in
            lastCalledFestivalId = festivalId
            return LocationVisibilityResult(value: expected, nextVisibilityTransition: nil)
        })
        let subject = make(usecase: mock)

        let request = Application.Request.make(
            method: .get, path: "/festivals/festival-1/locations", parameters: ["festivalId": "festival-1"])
        let response = try await subject.query(request, next: next)
        let actual = try [FloatLocation].from(response.body)

        #expect(response.statusCode == 200)
        #expect(response.headers["Cache-Control"] == "private, max-age=60")
        #expect(response.headers["Vary"] == "Authorization")
        #expect(actual == expected)
        #expect(lastCalledFestivalId == "festival-1")
    }

    @Test("認証付きの位置情報は保存しない")
    func get_認証付きは非保存() async throws {
        let location = FloatLocation.mock(id: "loc-1", districtId: "district-1")
        let mock = LocationUsecaseMock(getHandler: { _, _, _ in
            LocationVisibilityResult(value: location, nextVisibilityTransition: Date().addingTimeInterval(5))
        })
        let subject = make(usecase: mock)
        var request = Application.Request.make(
            method: .get,
            path: "/districts/district-1/locations",
            headers: ["Authorization": "Bearer token"],
            parameters: ["districtId": "district-1"]
        )
        request.user = .district("district-1")

        let response = try await subject.get(request, next: next)

        #expect(response.headers["Cache-Control"] == "private, no-store")
        #expect(response.headers["Vary"] == "Authorization")
    }

    @Test
    func put_正常() async throws {
        let location = FloatLocation.mock(id: "loc-1", districtId: "district-1")
        let mock = LocationUsecaseMock(putHandler: { item, _ in item })
        let subject = make(usecase: mock)

        let request = Application.Request.make(
            method: .put, path: "/districts/district-1/locations", body: try location.toString())
        let response = try await subject.put(request, next: next)
        let actual = try FloatLocation.from(response.body)

        #expect(response.statusCode == 200)
        #expect(actual == location)
        #expect(mock.putCallCount == 1)
    }

    @Test
    func put_DateをUnix秒で受け取り応答する() async throws {
        let expected = Date(timeIntervalSince1970: 1_700_000_000)
        var receivedTimestamp: Date?
        let mock = LocationUsecaseMock(putHandler: { location, _ in
            receivedTimestamp = location.timestamp
            return location
        })
        let subject = make(usecase: mock)
        let app = Application()
        app.put(path: "/districts/:districtId/locations", subject.put)
        let request = Application.Request.make(
            method: .put,
            path: "/districts/district-1/locations",
            body: """
                {"id":"loc-1","districtId":"district-1","coordinate":{"latitude":35,"longitude":139},"timestamp":1700000000}
                """
        )

        let response = await app.handle(request)
        let body = try #require(JSONSerialization.jsonObject(with: Data(response.body.utf8)) as? [String: Any])

        #expect(response.statusCode == 200)
        #expect(receivedTimestamp == expected)
        #expect(body["timestamp"] as? Double == expected.timeIntervalSince1970)
    }

    @Test
    func delete_正常() async throws {
        var lastCalledDistrictId: String?
        var lastCalledUser: UserRole?

        let mock = LocationUsecaseMock(
            deleteHandler: { districtId, user in
                lastCalledDistrictId = districtId
                lastCalledUser = user
            }
        )
        let subject = make(usecase: mock)

        var request = Application.Request.make(
            method: .delete,
            path: "/districts/district-1/locations",
            parameters: ["districtId": "district-1"]
        )
        request.user = .district("district-1")

        let response = try await subject.delete(request, next: next)

        #expect(response.statusCode == 200)
        #expect(response.body == "{}")
        #expect(lastCalledDistrictId == "district-1")
        #expect(lastCalledUser == .district("district-1"))
        #expect(mock.deleteCallCount == 1)
    }

    @Test
    func query_異常_ユースケースエラー透過() async {
        let mock = LocationUsecaseMock(queryHandler: { _, _, _ in throw TestError.intentional })
        let subject = make(usecase: mock)
        let request = Application.Request.make(
            method: .get,
            path: "/festivals/festival-1/locations",
            parameters: ["festivalId": "festival-1"]
        )

        await #expect(throws: TestError.intentional) {
            _ = try await subject.query(request, next: next)
        }
    }
}

private extension LocationControllerTest {
    var next: Handler {
        { _ in throw TestError.intentional }
    }

    func make(usecase: LocationUsecaseMock = .init()) -> LocationController {
        withDependencies {
            $0[LocationUsecaseKey.self] = usecase
        } operation: {
            LocationController()
        }
    }
}
