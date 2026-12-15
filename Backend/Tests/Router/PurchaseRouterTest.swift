import Dependencies
import Shared
import Testing
@testable import Backend

struct PurchaseRouterTest {
    @Test
    func sponsorshipPurchaseRoutes_登録されたV1PathだけControllerへ届く() async {
        let controller = PurchaseRouterControllerSpy()
        let app = withDependencies {
            $0[PurchaseControllerKey.self] = controller
        } operation: {
            Application { PurchaseRouter() }
        }
        let paths = [
            "/v1/festivals/festival-1/purchases",
            "/v1/purchases/lookup",
            "/v1/festivals/festival-1/sponsorships/entitlement",
        ]

        for path in paths {
            let response = await app.handle(.make(method: .post, path: path))
            #expect(response.statusCode == 200)
        }
        for path in [
            "/festivals/festival-1/purchases",
            "/purchases/lookup",
            "/festivals/festival-1/sponsorships/entitlement",
        ] {
            let response = await app.handle(.make(method: .post, path: path))
            #expect(response.statusCode == 404)
        }

        #expect(await controller.recorded() == ["claimSponsorship", "lookup", "entitlement"])
    }

    @Test
    func 既存Store購入と通知Pathは維持する() async {
        let controller = PurchaseRouterControllerSpy()
        let app = withDependencies {
            $0[PurchaseControllerKey.self] = controller
        } operation: {
            Application { PurchaseRouter() }
        }

        let purchase = await app.handle(.make(method: .post, path: "/stores/store-1/purchases"))
        let notification = await app.handle(.make(method: .post, path: "/app-store/notifications"))

        #expect(purchase.statusCode == 200)
        #expect(notification.statusCode == 200)
        #expect(await controller.recorded() == ["claim", "notification"])
    }
}

private actor PurchaseRouterControllerSpy: PurchaseControllerProtocol {
    private var calls: [String] = []

    func credits(_ request: Request, next: Handler) async throws -> Response {
        calls.append("credits")
        return try .success()
    }

    func history(_ request: Request, next: Handler) async throws -> Response {
        calls.append("history")
        return try .success()
    }

    func claim(_ request: Request, next: Handler) async throws -> Response {
        calls.append("claim")
        return try .success()
    }

    func claimSponsorship(_ request: Request, next: Handler) async throws -> Response {
        calls.append("claimSponsorship")
        return try .success()
    }

    func lookup(_ request: Request, next: Handler) async throws -> Response {
        calls.append("lookup")
        return try .success()
    }

    func entitlement(_ request: Request, next: Handler) async throws -> Response {
        calls.append("entitlement")
        return try .success()
    }

    func notification(_ request: Request, next: Handler) async throws -> Response {
        calls.append("notification")
        return try .success()
    }

    func recorded() -> [String] { calls }
}
