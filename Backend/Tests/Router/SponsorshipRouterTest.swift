import Dependencies
import Shared
import Testing
@testable import Backend

struct SponsorshipRouterTest {
    @Test
    func sponsorshipReadRoutes_登録されたV1PathだけControllerへ届く() async {
        let controller = SponsorshipRouterControllerSpy()
        let app = withDependencies {
            $0.sponsorshipController = controller
        } operation: {
            Application { SponsorshipRouter() }
        }
        let paths = [
            "/v1/festivals/festival-1/sponsorships",
            "/v1/festivals/festival-1/sponsorships/availability",
            "/v1/advertisers/me/sponsorships",
            "/v1/advertisers/me/purchases",
        ]

        for path in paths {
            let response = await app.handle(.make(method: .get, path: path))
            #expect(response.statusCode == 200)
        }
        for path in [
            "/festivals/festival-1/sponsorships",
            "/festivals/festival-1/sponsorships/availability",
            "/advertisers/me/sponsorships",
            "/advertisers/me/purchases",
        ] {
            let response = await app.handle(.make(method: .get, path: path))
            #expect(response.statusCode == 404)
        }

        #expect(
            await controller.recorded() == [
                "publicSponsorships", "availability", "advertiserSponsorships", "advertiserPurchases",
            ])
    }
}

private actor SponsorshipRouterControllerSpy: SponsorshipControllerProtocol {
    private var calls: [String] = []

    func publicSponsorships(_ request: Request, next: Handler) async throws -> Response {
        calls.append("publicSponsorships")
        return try .success()
    }

    func availability(_ request: Request, next: Handler) async throws -> Response {
        calls.append("availability")
        return try .success()
    }

    func advertiserSponsorships(_ request: Request, next: Handler) async throws -> Response {
        calls.append("advertiserSponsorships")
        return try .success()
    }

    func advertiserPurchases(_ request: Request, next: Handler) async throws -> Response {
        calls.append("advertiserPurchases")
        return try .success()
    }

    func recorded() -> [String] { calls }
}
