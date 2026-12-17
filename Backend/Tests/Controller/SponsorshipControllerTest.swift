import Dependencies
import Foundation
import Shared
import Testing
@testable import Backend

struct SponsorshipControllerTest {
    @Test("Controllerのlive依存を取得し、依存差し替えを受け付ける")
    func dependencyRegistration() {
        #expect(SponsorshipControllerKey.liveValue is SponsorshipController)
        let overridden = withDependencies {
            $0.sponsorshipController = SponsorshipController()
        } operation: {
            @Dependency(\.sponsorshipController) var controller
            return controller
        }
        #expect(overridden is SponsorshipController)
    }

    @Test("公開APIと広告主本人APIがUsecase結果を返し、本人向け応答を非キャッシュにする")
    func controllerRoutesSponsorshipResponses() async throws {
        let credit = PublicSponsorshipCredit(id: "public-id", name: "Sponsor", plan: .gold)
        let publicResult = SponsorshipCreditsResponse(
            festivalId: "festival-1", editionId: "edition-2026", credits: [credit]
        )
        let availability = SponsorshipAvailabilityResponse(editionId: "edition-2026", platinumCount: 21)
        let sponsorship = Sponsorship(
            id: "private-id", editionId: "edition-2026", ownerId: "owner-1",
            name: "Sponsor", plan: .gold, grantedAt: Date(timeIntervalSince1970: 100)
        )
        let advertiserSponsorship = AdvertiserSponsorship(festivalId: "festival-1", sponsorship: sponsorship)
        let purchase = PurchaseHistoryItem(
            transactionId: "transaction-1", productId: "sponsorship.gold.single",
            purchasedAt: Date(timeIntervalSince1970: 100), plan: .gold,
            festivalId: "festival-1", editionId: "edition-2026"
        )
        let user = UserRole.advertiser("owner-1")
        let spy = SponsorshipUsecaseSpy(
            publicResult: publicResult,
            availabilityResult: availability,
            advertiserSponsorshipsResult: [advertiserSponsorship],
            advertiserPurchasesResult: [purchase]
        )
        let subject = make(usecase: spy)

        let publicResponse = try await subject.publicSponsorships(
            request(path: "/v1/festivals/festival-1/sponsorships", festivalId: "festival-1"), next: next
        )
        let availabilityResponse = try await subject.availability(
            request(path: "/v1/festivals/festival-1/sponsorships/availability", festivalId: "festival-1"), next: next
        )
        var sponsorshipRequest = request(path: "/v1/advertisers/me/sponsorships")
        sponsorshipRequest.user = user
        let sponsorshipResponse = try await subject.advertiserSponsorships(sponsorshipRequest, next: next)
        var purchaseRequest = request(path: "/v1/advertisers/me/purchases")
        purchaseRequest.user = user
        let purchaseResponse = try await subject.advertiserPurchases(purchaseRequest, next: next)

        #expect(publicResponse.statusCode == 200)
        #expect(publicResponse.headers["Cache-Control"] == "private, no-store")
        #expect(try SponsorshipCreditsResponse.from(publicResponse.body).credits.map(\.id) == ["public-id"])
        #expect(availabilityResponse.statusCode == 200)
        #expect(try SponsorshipAvailabilityResponse.from(availabilityResponse.body).platinumCount == 21)
        #expect(sponsorshipResponse.headers["Cache-Control"] == "private, no-store")
        #expect(sponsorshipResponse.headers["Vary"] == "Authorization")
        #expect(try [AdvertiserSponsorship].from(sponsorshipResponse.body).first?.festivalId == "festival-1")
        #expect(purchaseResponse.headers["Cache-Control"] == "private, no-store")
        #expect(purchaseResponse.headers["Vary"] == "Authorization")
        #expect(try [PurchaseHistoryItem].from(purchaseResponse.body).first?.transactionId == "transaction-1")
        #expect(spy.publicFestivalIds == ["festival-1"])
        #expect(spy.availabilityFestivalIds == ["festival-1"])
        #expect(spy.sponsorshipUsers == [user])
        #expect(spy.purchaseUsers == [user])
    }

    @Test("祭典ID不足は公開協賛APIでエラーにする")
    func publicSponsorshipsRequiresFestivalId() async {
        let subject = make(usecase: SponsorshipUsecaseSpy())
        let request = Application.Request.make(method: .get, path: "/v1/festivals/sponsorships")

        await #expect(throws: Error.badRequest("送信されたデータが不十分です。")) {
            _ = try await subject.publicSponsorships(request, next: next)
        }
    }
}

private extension SponsorshipControllerTest {
    var next: Handler { { _ in throw TestError.intentional } }

    func request(path: String, festivalId: String? = nil) -> Request {
        Application.Request.make(
            method: .get,
            path: path,
            parameters: festivalId.map { ["festivalId": $0] } ?? [:]
        )
    }

    func make(usecase: SponsorshipUsecaseSpy) -> SponsorshipController {
        withDependencies {
            $0[SponsorshipUsecaseKey.self] = usecase
        } operation: {
            SponsorshipController()
        }
    }
}
