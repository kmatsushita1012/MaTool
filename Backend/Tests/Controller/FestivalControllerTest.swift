import Dependencies
import Shared
import Testing
@testable import Backend

struct FestivalControllerTest {
    @Test
    func get_正常() async throws {
        let expected = FestivalPack.mock(festival: .mock(id: "festival-1"))
        var lastCalledId: String?

        let mock = FestivalUsecaseMock(
            getHandler: { id in
                lastCalledId = id
                return expected
            }
        )
        let subject = make(usecase: mock)

        let request = Application.Request.make(
            method: .get,
            path: "/festivals/festival-1",
            parameters: ["festivalId": "festival-1"]
        )
        let response = try await subject.get(request, next: next)
        let actual = try FestivalPack.from(response.body)

        #expect(response.statusCode == 200)
        #expect(response.headers["Cache-Control"] == "private, max-age=43200")
        #expect(actual == expected)
        #expect(lastCalledId == "festival-1")
        #expect(mock.getCallCount == 1)
    }

    @Test
    func scan_正常() async throws {
        let festivals = [Festival.mock(id: "festival-1")]
        let mock = FestivalUsecaseMock(scanHandler: { festivals })
        let subject = make(usecase: mock)

        let request = Application.Request.make(method: .get, path: "/festivals")
        let response = try await subject.scan(request, next: next)
        let actual = try [Festival].from(response.body)

        #expect(response.statusCode == 200)
        #expect(response.headers["Cache-Control"] == "private, max-age=43200")
        #expect(actual == festivals)
        #expect(mock.scanCallCount == 1)
    }

    @Test
    func put_正常() async throws {
        let expected = FestivalPack.mock(festival: .mock(id: "festival-2"))
        var lastCalledUser: UserRole?

        let mock = FestivalUsecaseMock(
            putHandler: { pack, user in
                lastCalledUser = user
                return pack
            }
        )
        let subject = make(usecase: mock)

        let request = Application.Request.make(
            method: .put,
            path: "/festivals/festival-2",
            parameters: ["festivalId": "festival-2"],
            body: try expected.toString()
        )
        let response = try await subject.put(request, next: next)
        let actual = try FestivalPack.from(response.body)

        #expect(response.statusCode == 200)
        #expect(actual == expected)
        #expect(lastCalledUser == .guest)
        #expect(mock.putCallCount == 1)
    }

    @Test
    func get_異常_パラメータ不足() async {
        let subject = make()
        let request = Application.Request.make(method: .get, path: "/festivals")

        await #expect(throws: Error.badRequest("送信されたデータが不十分です。")) {
            _ = try await subject.get(request, next: next)
        }
    }

    @Test
    func scan_異常_ユースケースエラー透過() async {
        let subject = make(usecase: FestivalUsecaseMock(scanHandler: { throw TestError.intentional }))
        let request = Application.Request.make(method: .get, path: "/festivals")

        await #expect(throws: TestError.intentional) {
            _ = try await subject.scan(request, next: next)
        }
    }
}

private extension FestivalControllerTest {
    var next: Handler {
        { _ in throw TestError.intentional }
    }

    func make(usecase: FestivalUsecaseMock = .init()) -> FestivalController {
        withDependencies {
            $0[FestivalUsecaseKey.self] = usecase
        } operation: {
            FestivalController()
        }
    }
}
