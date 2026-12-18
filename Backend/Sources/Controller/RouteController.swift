//
//  RouteController.swift
//  matool-backend
//
//  Created by 松下和也 on 2025/11/30.
//

import Dependencies
import Shared

// MARK: - Dependencies
enum RouteControllerKey: DependencyKey {
    static let liveValue: any RouteControllerProtocol = RouteController()
}

// MARK: - RouteControllerProtocol
protocol RouteControllerProtocol: Sendable {
    func get(_ request: Request, next: Handler) async throws -> Response
    func query(_ request: Request, next: Handler) async throws -> Response
    func history(_ request: Request, next: Handler) async throws -> Response
    func post(_ request: Request, next: Handler) async throws -> Response
    func put(_ request: Request, next: Handler) async throws -> Response
    func delete(_ request: Request, next: Handler) async throws -> Response
}

// MARK: - RouteController
struct RouteController: RouteControllerProtocol {

    @Dependency(RouteUsecaseKey.self) var usecase

    init() {}

    func get(_ request: Request, next: Handler) async throws -> Response {
        let id = try request.parameter("routeId", as: String.self)
        let user = request.user ?? .guest
        let result = try await usecase.get(id: id, user: user)
        let cachePolicy: ResponseCachePolicy =
            request.isAnonymous
            ? .privateCache(maxAge: ResponseCachePolicy.routeMaxAge)
            : .noStore
        return try .success(result, cachePolicy: cachePolicy, varyByAuthorization: true)
    }

    func query(_ request: Request, next: Handler) async throws -> Response {
        let districtId = try request.parameter("districtId", as: String.self)
        let type: RouteQueryType
        if let value = request.parameters["year"] {
            if value == "latest" {
                type = .latest
            } else if value == "all" {
                type = .all
            } else if let year = Int(value) {
                type = .year(year)
            } else {
                throw Error.badRequest("年度の指定が不正です。")
            }
        } else {
            type = .all
        }
        let user = request.user ?? .guest
        let result = try await usecase.query(by: districtId, type: type, user: user)
        let cachePolicy: ResponseCachePolicy =
            request.isAnonymous
            ? .privateCache(maxAge: ResponseCachePolicy.routeMaxAge)
            : .noStore
        return try .success(result, cachePolicy: cachePolicy, varyByAuthorization: true)
    }

    func history(_ request: Request, next: Handler) async throws -> Response {
        let districtId = try request.parameter("districtId", as: String.self)
        guard let editionId = request.parameters["editionId"], !editionId.isEmpty else {
            throw Error.badRequest("Editionの指定が必要です。")
        }
        let result = try await usecase.history(districtId: districtId, before: editionId, user: request.user ?? .guest)
        return try .success(result, varyByAuthorization: true)
    }

    func post(_ request: Request, next: Handler) async throws -> Response {
        let districtId = try request.parameter("districtId", as: String.self)
        let body = try request.body(as: RoutePack.self)
        let user = request.user ?? .guest
        let result = try await usecase.post(districtId: districtId, pack: body, user: user)
        return try .success(result)
    }

    func put(_ request: Request, next: Handler) async throws -> Response {
        let id = try request.parameter("routeId", as: String.self)
        let body = try request.body(as: RoutePack.self)
        let user = request.user ?? .guest
        let result = try await usecase.put(id: id, pack: body, user: user)
        return try .success(result)
    }

    func delete(_ request: Request, next: Handler) async throws -> Response {
        let id = try request.parameter("routeId", as: String.self)
        let user = request.user ?? .guest
        try await usecase.delete(id: id, user: user)
        return try .success()
    }
}
