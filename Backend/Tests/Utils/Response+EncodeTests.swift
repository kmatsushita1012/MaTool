import Foundation
import Shared
import Testing
@testable import Backend

struct ResponseEncodeTests {
    @Test("既定の成功レスポンスは保存せずJSONを返す")
    func encodesSuccessResponse() throws {
        let response = try Application.Response.success(Payload(name: "掛川祭", count: 2))
        let decoded = try Payload.from(response.body)

        #expect(response.statusCode == 200)
        #expect(response.headers["Content-Type"] == "application/json")
        #expect(response.headers["Cache-Control"] == "private, no-store")
        #expect(decoded.name == "掛川祭")
        #expect(decoded.count == 2)
    }

    @Test("公開成功レスポンスは指定した鮮度とVaryを返す")
    func cacheableSuccessResponse() throws {
        let response = try Application.Response.success(
            Payload(name: "Guest", count: 1),
            cachePolicy: .privateCache(maxAge: 3_600),
            varyByAuthorization: true
        )

        #expect(response.statusCode == 200)
        #expect(response.headers["Content-Type"] == "application/json")
        #expect(response.headers["Cache-Control"] == "private, max-age=3600")
        #expect(response.headers["Vary"] == "Authorization")
        #expect(try Payload.from(response.body).name == "Guest")
    }

    @Test("位置の公開境界より前にキャッシュ期限を切り、境界後は最長60秒にする")
    func boundedFloatLocationMaxAge() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        #expect(ResponseCachePolicy.boundedFloatLocationMaxAge(now: now, nextVisibilityTransition: nil) == 60)
        #expect(
            ResponseCachePolicy.boundedFloatLocationMaxAge(
                now: now, nextVisibilityTransition: now.addingTimeInterval(120)) == 60)
        #expect(
            ResponseCachePolicy.boundedFloatLocationMaxAge(
                now: now, nextVisibilityTransition: now.addingTimeInterval(30.9)) == 30)
        #expect(
            ResponseCachePolicy.boundedFloatLocationMaxAge(
                now: now, nextVisibilityTransition: now) == 0)
    }

    @Test("空の成功レスポンスは有効な空JSONオブジェクトを持つ")
    func successWithoutPayloadIsEmptyJSONObject() throws {
        let response = try Application.Response.success()

        #expect(response.statusCode == 200)
        #expect(response.headers["Content-Type"] == "application/json")
        #expect(response.headers["Cache-Control"] == "private, no-store")
        #expect(response.body == "{}")
    }

    @Test("廃止APIは410 GoneとJSONエラーを返す")
    func goneResponse() throws {
        let response = Application.Response.gone()
        let body = try ErrorResponse.from(response.body)

        #expect(response.statusCode == 410)
        #expect(response.headers["Content-Type"] == "application/json")
        #expect(response.headers["Cache-Control"] == "private, no-store")
        #expect(body.message == "Gone")
        #expect(body.localizedDescription == "このAPIは廃止されました。アプリを最新バージョンにアップデートしてください。")
    }

    @Test("エンコードに失敗したら成功レスポンスにせずエラーを返す")
    func encodingFailureIsNotSilenced() {
        do {
            _ = try Application.Response.success(FailingEncodable())
            Issue.record("不正なモデルのエンコードが成功しました")
        } catch let error as Error {
            #expect(error.statusCode == 500)
            #expect(error.localizedDescription == "エンコードに失敗しました。")
        } catch {
            Issue.record("予期しないエラー: \(error)")
        }
    }

    @Test("アプリケーションの認可失敗は403と詳細メッセージに変換する")
    func mapsKnownErrorsToHTTP() throws {
        let response = Application.Response.error(Error.forbidden("権限がありません"))
        let body = try ErrorResponse.from(response.body)

        #expect(response.statusCode == 403)
        #expect(response.headers["Content-Type"] == "application/json")
        #expect(response.headers["Cache-Control"] == "private, no-store")
        #expect(body.message == "権限がありません")
        #expect(body.localizedDescription == "権限がありません")
    }

    @Test("未知のエラーは内部詳細を漏らさず汎用500を返す")
    func hidesUnknownErrors() throws {
        let response = Application.Response.error(Failure.privateError)
        let body = try ErrorResponse.from(response.body)

        #expect(response.statusCode == 500)
        #expect(response.headers["Content-Type"] == "application/json")
        #expect(response.headers["Cache-Control"] == "private, no-store")
        #expect(body.message == "Internal Server Error")
        #expect(body.localizedDescription == "予期しないエラーが発生しました。")
    }
}

private struct Payload: Codable {
    let name: String
    let count: Int
}

private enum Failure: Swift.Error {
    case privateError
}

private struct FailingEncodable: Encodable {
    func encode(to encoder: Encoder) throws {
        throw Failure.privateError
    }
}
