//
//  Response+.swift
//  matool-backend
//
//  Created by 松下和也 on 2025/11/23.
//

import Shared
import Foundation

enum ResponseCachePolicy: Sendable {
    case noStore
    case privateCache(maxAge: Int)

    static let floatLocationMaxAge = 60
    static let routeMaxAge = 60 * 60
    static let districtListMaxAge = 60 * 60
    static let catalogMaxAge = 12 * 60 * 60

    var cacheControl: String {
        switch self {
        case .noStore:
            "private, no-store"
        case .privateCache(let maxAge):
            "private, max-age=\(max(0, maxAge))"
        }
    }

    static func boundedFloatLocationMaxAge(now: Date, nextVisibilityTransition: Date?) -> Int {
        guard let nextVisibilityTransition else { return floatLocationMaxAge }
        return min(floatLocationMaxAge, max(0, Int(nextVisibilityTransition.timeIntervalSince(now))))
    }
}

extension Application.Response {
    static func success<T: Encodable>(
        _ body: T,
        cachePolicy: ResponseCachePolicy = .noStore,
        varyByAuthorization: Bool = false
    ) throws -> Self {
        guard let json = try? body.toString() else {
            throw Error.encodingError("エンコードに失敗しました。")
        }
        var headers = [
            "Content-Type": "application/json",
            "Cache-Control": cachePolicy.cacheControl
        ]
        if varyByAuthorization {
            headers["Vary"] = "Authorization"
        }
        return .init(
            statusCode: 200,
            headers: headers,
            body: json
        )
    }

    static func success() throws -> Self {
        return .init(
            statusCode: 200,
            headers: ["Content-Type": "application/json", "Cache-Control": ResponseCachePolicy.noStore.cacheControl],
            body: "{}"
        )
    }

    static func gone() -> Self {
        let body = ErrorResponse(message: "Gone", localizedDescription: "このAPIは廃止されました。アプリを最新バージョンにアップデートしてください。")
        return .init(
            statusCode: 410,
            headers: ["Content-Type": "application/json", "Cache-Control": ResponseCachePolicy.noStore.cacheControl],
            body: (try? body.toString()) ?? "{}"
        )
    }
}

extension Application.Response {
    static func error(_ error: Swift.Error) -> Self {
        print(error)
        if let apiError = error as? Error {
            let body = apiError.response

            return Self(
                statusCode: apiError.statusCode,
                headers: [
                    "Content-Type": "application/json", "Cache-Control": ResponseCachePolicy.noStore.cacheControl
                ],
                body: (try? body.toString()) ?? "{}"
            )
        } else {
            let body = ErrorResponse(message: "Internal Server Error", localizedDescription: "予期しないエラーが発生しました。")

            return Self(
                statusCode: 500,
                headers: [
                    "Content-Type": "application/json", "Cache-Control": ResponseCachePolicy.noStore.cacheControl
                ],
                body: (try? body.toString()) ?? "{}"
            )
        }
    }
}
