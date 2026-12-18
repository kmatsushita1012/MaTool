import Dependencies
import Shared

enum SponsorshipControllerKey: DependencyKey {
    static let liveValue: any SponsorshipControllerProtocol = SponsorshipController()
}

extension DependencyValues {
    var sponsorshipController: any SponsorshipControllerProtocol {
        get { self[SponsorshipControllerKey.self] }
        set { self[SponsorshipControllerKey.self] = newValue }
    }
}

protocol SponsorshipControllerProtocol: Sendable {
    func publicSponsorships(_ request: Request, next: Handler) async throws -> Response
    func availability(_ request: Request, next: Handler) async throws -> Response
    func advertiserSponsorships(_ request: Request, next: Handler) async throws -> Response
    func advertiserPurchases(_ request: Request, next: Handler) async throws -> Response
}

struct SponsorshipController: SponsorshipControllerProtocol {
    @Dependency(\.sponsorshipUsecase) private var usecase

    func publicSponsorships(_ request: Request, next: Handler) async throws -> Response {
        try .success(await usecase.publicSponsorships(festivalId: request.parameter("festivalId", as: String.self)))
    }

    func availability(_ request: Request, next: Handler) async throws -> Response {
        try .success(await usecase.availability(festivalId: request.parameter("festivalId", as: String.self)))
    }

    func advertiserSponsorships(_ request: Request, next: Handler) async throws -> Response {
        try .success(await usecase.advertiserSponsorships(user: request.user ?? .guest), varyByAuthorization: true)
    }

    func advertiserPurchases(_ request: Request, next: Handler) async throws -> Response {
        try .success(await usecase.advertiserPurchases(user: request.user ?? .guest), varyByAuthorization: true)
    }
}
