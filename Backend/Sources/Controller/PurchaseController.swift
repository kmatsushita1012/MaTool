import Dependencies
import Shared

enum PurchaseControllerKey: DependencyKey {
    static let liveValue: any PurchaseControllerProtocol = PurchaseController()
}

protocol PurchaseControllerProtocol: Sendable {
    func credits(_ request: Request, next: Handler) async throws -> Response
    func history(_ request: Request, next: Handler) async throws -> Response
    func claim(_ request: Request, next: Handler) async throws -> Response
    func claimSponsorship(_ request: Request, next: Handler) async throws -> Response
    func lookup(_ request: Request, next: Handler) async throws -> Response
    func entitlement(_ request: Request, next: Handler) async throws -> Response
    func notification(_ request: Request, next: Handler) async throws -> Response
}

struct PurchaseController: PurchaseControllerProtocol {
    @Dependency(PurchaseUsecaseKey.self) var usecase

    func credits(_ request: Request, next: Handler) async throws -> Response {
        let storeId = try request.parameter("storeId", as: String.self)
        return try .success(
            await usecase.credits(storeId: storeId, user: request.user ?? .guest),
            varyByAuthorization: true
        )
    }

    func history(_ request: Request, next: Handler) async throws -> Response {
        let storeId = try request.parameter("storeId", as: String.self)
        return try .success(
            await usecase.history(storeId: storeId, user: request.user ?? .guest),
            varyByAuthorization: true
        )
    }

    func claim(_ request: Request, next: Handler) async throws -> Response {
        let storeId = try request.parameter("storeId", as: String.self)
        let body = try request.body(as: PurchaseClaimRequest.self)
        return try .success(
            await usecase.claim(
                storeId: storeId, signedTransactionInfo: body.signedTransactionInfo, user: request.user ?? .guest))
    }

    func claimSponsorship(_ request: Request, next: Handler) async throws -> Response {
        let festivalId = try request.parameter("festivalId", as: String.self)
        let body = try request.body(as: PurchaseClaimRequest.self)
        guard let name = body.name else { throw Error.badRequest("協賛名を入力してください。") }
        return try .success(
            await usecase.claimSponsorship(
                festivalId: festivalId,
                signedTransactionInfo: body.signedTransactionInfo,
                name: name,
                user: request.user ?? .guest
            ))
    }

    func lookup(_ request: Request, next: Handler) async throws -> Response {
        let body = try request.body(as: PurchaseLookupRequest.self)
        return try .success(
            await usecase.lookup(signedTransactionInfo: body.signedTransactionInfo, user: request.user ?? .guest),
            varyByAuthorization: true
        )
    }

    func entitlement(_ request: Request, next: Handler) async throws -> Response {
        let festivalId = try request.parameter("festivalId", as: String.self)
        let body = try request.body(as: SponsorshipEntitlementRequest.self)
        return try .success(
            await usecase.entitlement(
                festivalId: festivalId,
                signedTransactionInfos: body.signedTransactionInfos,
                user: request.user ?? .guest
            ),
            varyByAuthorization: true
        )
    }

    func notification(_ request: Request, next: Handler) async throws -> Response {
        let body = try request.body(as: AppStoreNotificationRequest.self)
        try await usecase.applyNotification(signedPayload: body.signedPayload)
        return try .success()
    }
}
