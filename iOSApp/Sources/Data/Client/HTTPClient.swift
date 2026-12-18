//
//  HTTPClient.swift
//  MaTool
//
//  Created by 松下和也 on 2025/08/19.
//

import Foundation
import Dependencies
import Shared
import CryptoKit

struct AuthenticationExpiredEvent: Equatable, Sendable {
    let accessTokenFingerprint: String

    init(accessToken: String) {
        accessTokenFingerprint = Self.fingerprint(for: accessToken)
    }

    static func fingerprint(for accessToken: String) -> String {
        Data(SHA256.hash(data: Data(accessToken.utf8))).base64EncodedString()
    }
}

protocol AuthenticationExpiredEventClientProtocol: Sendable {
    func events() async -> AsyncStream<AuthenticationExpiredEvent>
    func publish(accessToken: String) async
}

actor AuthenticationExpiredEventClient: AuthenticationExpiredEventClientProtocol {
    private var continuations: [UUID: AsyncStream<AuthenticationExpiredEvent>.Continuation] = [:]

    func events() async -> AsyncStream<AuthenticationExpiredEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<AuthenticationExpiredEvent>.makeStream(
            bufferingPolicy: .bufferingNewest(16)
        )
        continuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeContinuation(id: id) }
        }
        return stream
    }

    func publish(accessToken: String) async {
        let event = AuthenticationExpiredEvent(accessToken: accessToken)
        continuations.values.forEach { $0.yield(event) }
    }

    private func removeContinuation(id: UUID) {
        continuations[id] = nil
    }
}

enum AuthenticationExpiredEventClientKey: DependencyKey {
    static let liveValue: any AuthenticationExpiredEventClientProtocol = AuthenticationExpiredEventClient()
}

//MARK: - Dependencies
enum HTTPClientKey: DependencyKey {
    static let liveValue: any HTTPClientProtocol = {
        @Dependency(\.values.apiBaseUrl) var apiBaseUrl
        #if DEBUG
            @Dependency(UserDefaltsManagerKey.self) var userDefaultsManager
            let environment = userDefaultsManager.debugAPIEnvironment ?? .dev
            let customStage = userDefaultsManager.debugAPICustomStage ?? ""
            let resolvedBaseURL = environment.baseURL(baseURL: apiBaseUrl, customStage: customStage)
        #else
            let resolvedBaseURL = apiBaseUrl
        #endif
        return HTTPClient.withDefaultTimeout(
            base: resolvedBaseURL
        )
    }()
}

extension DependencyValues {
    var authenticationExpiredEventClient: any AuthenticationExpiredEventClientProtocol {
        get { self[AuthenticationExpiredEventClientKey.self] }
        set { self[AuthenticationExpiredEventClientKey.self] = newValue }
    }

    var httpClient: any HTTPClientProtocol {
        get { self[HTTPClientKey.self] }
        set { self[HTTPClientKey.self] = newValue }
    }
}

// MARK: - APIClientProtocol
protocol HTTPClientProtocol: Sendable {
    func request<Response: Decodable, Body: Encodable>(
        path: String,
        method: String,
        query: [String: Any],
        body: Body?,
        accessToken: String?,
        isCache: Bool
    ) async throws -> Response

    func request<Response: Decodable>(
        path: String,
        method: String,
        query: [String: Any],
        accessToken: String?,
        isCache: Bool
    ) async throws -> Response

    func get<Response: Decodable>(
        path: String,
        query: [String: Any],
        accessToken: String?,
        isCache: Bool
    ) async throws -> Response

    func post<Response: Decodable, Body: Encodable>(
        path: String,
        body: Body,
        query: [String: Any],
        accessToken: String?
    ) async throws -> Response

    func post<Body: Encodable>(
        path: String,
        body: Body,
        query: [String: Any],
        accessToken: String?
    ) async throws

    func put<Response: Decodable, Body: Encodable>(
        path: String,
        body: Body,
        query: [String: Any],
        accessToken: String?
    ) async throws -> Response

    func delete<Response: Decodable>(
        path: String,
        query: [String: Any],
        accessToken: String?
    ) async throws -> Response

    func delete(
        path: String,
        query: [String: Any],
        accessToken: String?
    ) async throws
}

// MARK: - APIClient
actor HTTPClient: HTTPClientProtocol {
    private let base: String
    private let session: URLSession
    private let jsonEncoder: JSONEncoder
    private let jsonDecoder: JSONDecoder
    @Dependency(AuthenticationExpiredEventClientKey.self) private var authenticationExpiredEventClient

    private struct EmptyBody: Encodable {}
    private struct EmptyResponse: Decodable {}

    init(base: String, session: URLSession = .shared) {
        self.base = base
        self.session = session
        self.jsonEncoder = Self.makeJSONEncoder()
        self.jsonDecoder = Self.makeJSONDecoder()
    }

    init(base: String, timeoutIntervalForRequest: TimeInterval = 10, timeoutIntervalForResource: TimeInterval = 30) {
        self.base = base
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = timeoutIntervalForRequest
        config.timeoutIntervalForResource = timeoutIntervalForResource
        self.session = URLSession(configuration: config)
        self.jsonEncoder = Self.makeJSONEncoder()
        self.jsonDecoder = Self.makeJSONDecoder()
    }

    func request<Response: Decodable, Body: Encodable>(
        path: String,
        method: String = "GET",
        query: [String: Any] = [:],
        body: Body? = nil,
        accessToken: String? = nil,
        isCache: Bool = false
    ) async throws -> Response {
        let url = try makeURL(path: path, query: query)

        let bodyData = try await encodeBody(body)

        // Build request and execute
        let urlRequest = makeRequest(
            url: url,
            method: method,
            bodyData: bodyData ?? nil,
            accessToken: accessToken,
            isCache: isCache
        )
        let (data, http): (Data, HTTPURLResponse?)
        do {
            (data, http) = try await execute(request: urlRequest)
        } catch {
            throw AppError(statusCode: nil, message: "実行中にエラーが発生しました。インターネット接続を確認してください。")
        }

        if let http, !(200...299).contains(http.statusCode) {
            if http.statusCode == 401, let accessToken {
                await authenticationExpiredEventClient.publish(accessToken: accessToken)
            }
            throw makeHTTPError(statusCode: http.statusCode, data: data)
        }

        if let http, (200...399).contains(http.statusCode), method != "GET", method != "HEAD" {
            invalidateCache(for: url)
        }

        let response: Response = try await decodeResponse(from: data)
        if method == "GET", !isCache {
            invalidateCache(for: url)
        }
        return response
    }

    func request<Response: Decodable>(
        path: String,
        method: String = "GET",
        query: [String: Any] = [:],
        accessToken: String? = nil,
        isCache: Bool = false
    ) async throws -> Response {
        try await request(
            path: path, method: method, query: query, body: Optional<EmptyBody>.none, accessToken: accessToken,
            isCache: isCache)
    }

    func get<Response: Decodable>(
        path: String, query: [String: Any] = [:], accessToken: String? = nil, isCache: Bool = false
    ) async throws -> Response {
        try await request(
            path: path, method: "GET", query: query, body: Optional<EmptyBody>.none, accessToken: accessToken,
            isCache: isCache)
    }

    func post<Response: Decodable, Body: Encodable>(
        path: String, body: Body, query: [String: Any] = [:], accessToken: String? = nil
    ) async throws -> Response {
        try await request(
            path: path, method: "POST", query: query, body: body, accessToken: accessToken, isCache: false)
    }

    func post<Body: Encodable>(path: String, body: Body, query: [String: Any] = [:], accessToken: String? = nil)
        async throws
    {
        try await sendWithoutResponse(path: path, method: "POST", query: query, body: body, accessToken: accessToken)
    }

    func put<Response: Decodable, Body: Encodable>(
        path: String, body: Body, query: [String: Any] = [:], accessToken: String? = nil
    ) async throws -> Response {
        try await request(path: path, method: "PUT", query: query, body: body, accessToken: accessToken, isCache: false)
    }

    func delete<Response: Decodable>(path: String, query: [String: Any] = [:], accessToken: String? = nil) async throws
        -> Response
    {
        try await request(
            path: path, method: "DELETE", query: query, body: Optional<EmptyBody>.none, accessToken: accessToken,
            isCache: false)
    }

    func delete(path: String, query: [String: Any] = [:], accessToken: String? = nil) async throws {
        try await sendWithoutResponse(
            path: path, method: "DELETE", query: query, body: Optional<EmptyBody>.none, accessToken: accessToken)
    }

    private func sendWithoutResponse<Body: Encodable>(
        path: String,
        method: String,
        query: [String: Any],
        body: Body?,
        accessToken: String?
    ) async throws {
        let url = try makeURL(path: path, query: query)
        let bodyData = try await encodeBody(body)
        let urlRequest = makeRequest(
            url: url,
            method: method,
            bodyData: bodyData,
            accessToken: accessToken,
            isCache: false
        )
        let (data, http): (Data, HTTPURLResponse?)
        do {
            (data, http) = try await execute(request: urlRequest)
        } catch {
            throw AppError(statusCode: nil, message: "実行中にエラーが発生しました。インターネット接続を確認してください。")
        }
        guard let http, (200...299).contains(http.statusCode) else {
            if http?.statusCode == 401, let accessToken {
                await authenticationExpiredEventClient.publish(accessToken: accessToken)
            }
            throw makeHTTPError(
                statusCode: http?.statusCode,
                data: data
            )
        }
        invalidateCache(for: url)
    }

    private func makeHTTPError(statusCode: Int?, data: Data) -> AppError {
        let commonResponse = try? jsonDecoder.decode(ErrorResponse.self, from: data)
        let message =
            commonResponse?.localizedDescription
            ?? Self.messageFromErrorResponse(data)
            ?? "サーバーからエラー応答を受け取りました。"
        return AppError(statusCode: statusCode, message: message)
    }

    private static func messageFromErrorResponse(_ data: Data) -> String? {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["localizedDescription", "message", "detail", "error"] {
                if let value = object[key] as? String {
                    let message = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !message.isEmpty { return message }
                }
            }
        }

        guard
            let body = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
            !body.isEmpty
        else {
            return nil
        }
        return String(body.prefix(500))
    }

    private func makeURL(path: String, query: [String: Any]) throws -> URL {
        guard var components = URLComponents(string: base + path) else {
            throw AppError.system(.invalidURL("URLComponents の生成に失敗しました。"))
        }
        if !query.isEmpty {
            components.queryItems = query.compactMap { key, value in
                switch value {
                case let v as String: return URLQueryItem(name: key, value: v)
                case let v as Int: return URLQueryItem(name: key, value: String(v))
                case let v as Double: return URLQueryItem(name: key, value: String(v))
                case let v as Bool: return URLQueryItem(name: key, value: v ? "true" : "false")
                default: return nil
                }
            }
        }
        guard let url = components.url else {
            throw AppError.system(.invalidURL("URL の生成に失敗しました。"))
        }
        return url
    }

    private func makeRequest(url: URL, method: String, bodyData: Data? = nil, accessToken: String?, isCache: Bool)
        -> URLRequest
    {
        var request = URLRequest(url: url)
        request.httpMethod = method
        // Public GETs use HTTP response directives. Authenticated requests must revalidate and stay out of caches.
        if isCache && accessToken == nil && method == "GET" {
            request.cachePolicy = .useProtocolCachePolicy
        } else {
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        }
        if let token = accessToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let bodyData = bodyData {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData
        }
        return request
    }

    private func encodeBody<Body: Encodable>(_ body: Body?) async throws -> Data? {
        guard let body else { return nil }
        do {
            return try await Task.detached(priority: nil) { [jsonEncoder] in
                try jsonEncoder.encode(body)
            }.value
        } catch {
            throw AppError.system(.encoding(error.localizedDescription))
        }
    }

    private func decodeResponse<Response: Decodable>(from data: Data) async throws -> Response {
        do {
            return try await Task.detached(priority: nil) { [jsonDecoder] in
                try jsonDecoder.decode(Response.self, from: data)
            }.value
        } catch {
            throw AppError.system(.decoding(Self.decodingFailureMessage(error)))
        }
    }

    private static func decodingFailureMessage(_ error: Error) -> String {
        func path(_ codingPath: [any CodingKey]) -> String {
            codingPath.map(\.stringValue).joined(separator: ".")
        }

        switch error {
        case let DecodingError.keyNotFound(key, context):
            let fieldPath = path(context.codingPath + [key])
            return "応答に必須項目「\(fieldPath)」がありません。"
        case let DecodingError.valueNotFound(type, context):
            let fieldPath = path(context.codingPath)
            return "応答の「\(fieldPath)」が空です（\(type)）。"
        case let DecodingError.typeMismatch(type, context):
            let fieldPath = path(context.codingPath)
            return "応答の「\(fieldPath)」の型が一致しません（\(type)）。"
        case let DecodingError.dataCorrupted(context):
            let fieldPath = path(context.codingPath)
            return "応答の「\(fieldPath)」を読み取れませんでした。"
        default:
            return error.localizedDescription
        }
    }

    private func execute(request: URLRequest) async throws -> (Data, HTTPURLResponse?) {
        let (data, response) = try await session.data(for: request)
        return (data, response as? HTTPURLResponse)
    }

    private func invalidateCache(for url: URL) {
        session.configuration.urlCache?.removeCachedResponse(for: URLRequest(url: url))
    }

    static func withDefaultTimeout(base: String) -> HTTPClient {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 30
        config.urlCache = URLCache(memoryCapacity: 10 * 1024 * 1024, diskCapacity: 0)
        return HTTPClient(base: base, session: URLSession(configuration: config))
    }

    private static func makeJSONEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    private static func makeJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}

// MARK: - APIClientProtocol+
extension HTTPClientProtocol {
    // デフォルト値付き request
    func request<Response: Decodable, Body: Encodable>(
        path: String,
        method: String,
        query: [String: Any] = [:],
        body: Body? = nil,
        accessToken: String? = nil,
        isCache: Bool = true
    ) async throws -> Response {
        try await self.request(
            path: path,
            method: method,
            query: query,
            body: body,
            accessToken: accessToken,
            isCache: isCache
        )
    }

    func request<Response: Decodable>(
        path: String,
        method: String,
        query: [String: Any] = [:],
        accessToken: String? = nil,
        isCache: Bool = true
    ) async throws -> Response {
        try await self.request(
            path: path,
            method: method,
            query: query,
            accessToken: accessToken,
            isCache: isCache
        )
    }

    func get<Response: Decodable>(
        path: String,
        query: [String: Any] = [:],
        accessToken: String? = nil,
        isCache: Bool = true
    ) async throws -> Response {
        try await self.get(
            path: path,
            query: query,
            accessToken: accessToken,
            isCache: isCache
        )
    }

    func post<Response: Decodable, Body: Encodable>(
        path: String,
        body: Body,
        query: [String: Any] = [:],
        accessToken: String? = nil
    ) async throws -> Response {
        try await self.post(
            path: path,
            body: body,
            query: query,
            accessToken: accessToken
        )
    }

    func post<Body: Encodable>(
        path: String,
        body: Body,
        query: [String: Any] = [:],
        accessToken: String? = nil
    ) async throws {
        try await self.post(path: path, body: body, query: query, accessToken: accessToken)
    }

    func delete(
        path: String,
        query: [String: Any] = [:],
        accessToken: String? = nil
    ) async throws {
        try await self.delete(
            path: path,
            query: query,
            accessToken: accessToken
        )
    }

    func put<Response: Decodable, Body: Encodable>(
        path: String,
        body: Body,
        query: [String: Any] = [:],
        accessToken: String? = nil
    ) async throws -> Response {
        try await self.put(
            path: path,
            body: body,
            query: query,
            accessToken: accessToken
        )
    }

    func delete<Response: Decodable>(
        path: String,
        query: [String: Any] = [:],
        accessToken: String? = nil
    ) async throws -> Response {
        try await self.delete(
            path: path,
            query: query,
            accessToken: accessToken
        )
    }
}
