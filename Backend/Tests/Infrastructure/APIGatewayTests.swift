import Foundation
import AWSLambdaEvents
import AWSLambdaRuntime
import Testing
@testable import Backend

struct APIGatewayTests {
    @Test("API Gateway v2イベントをdecodeし、handlerの結果をLambdaレスポンスJSONへencodeする")
    func decodesEventAndEncodesHandlerResponse() async throws {
        let event = Data(
            """
            {
              "version": "2.0",
              "routeKey": "ANY /{proxy+}",
              "rawPath": "/echo/resource-1",
              "rawQueryString": "include=all",
              "headers": {
                "content-type": "application/json"
              },
              "queryStringParameters": {
                "include": "all"
              },
              "pathParameters": {
                "proxy": "echo/resource-1"
              },
              "requestContext": {
                "accountId": "123456789012",
                "apiId": "api123",
                "domainName": "api.example.com",
                "domainPrefix": "api",
                "stage": "$default",
                "requestId": "request-id",
                "http": {
                  "method": "POST",
                  "path": "/echo/resource-1",
                  "protocol": "HTTP/1.1",
                  "sourceIp": "127.0.0.1",
                  "userAgent": "test-agent"
                },
                "time": "18/Dec/2026:00:00:00 +0000",
                "timeEpoch": 1797552000000
              },
              "body": "{\\"message\\":\\"hello\\"}",
              "isBase64Encoded": false
            }
            """.utf8
        )
        let request = try JSONDecoder().decode(APIGatewayV2Request.self, from: event)
        let context = LambdaContext(
            requestID: "request-id",
            traceID: "trace-id",
            tenantID: nil,
            invokedFunctionARN: "arn:aws:lambda:us-east-1:123456789012:function:test",
            deadline: LambdaClock().now
        )

        let lambdaResponse = try await APIGatewayTestApplication.handler(request: request, context: context)
        let responseData = try JSONEncoder().encode(lambdaResponse)
        let response = try JSONDecoder().decode(APIGatewayV2Response.self, from: responseData)
        let serializedResponse = try #require(JSONSerialization.jsonObject(with: responseData) as? [String: Any])
        let serializedHeaders = try #require(serializedResponse["headers"] as? [String: String])

        #expect(response.statusCode.code == 200)
        #expect(
            serializedHeaders.contains {
                $0.key.caseInsensitiveCompare("content-type") == .orderedSame && $0.value == "application/json"
            })

        let body = try #require(response.body)
        let snapshot = try JSONDecoder().decode(RequestSnapshot.self, from: Data(body.utf8))
        #expect(snapshot.method == "POST")
        #expect(snapshot.path == "/echo/resource-1")
        #expect(snapshot.parameters == ["include": "all", "resourceId": "resource-1"])
        #expect(snapshot.contentType == "application/json")
        #expect(snapshot.body == "{\"message\":\"hello\"}")
    }
}

private enum APIGatewayTestApplication: APIGateway {
    static let app: Application = {
        let app = Application()
        app.post(path: "/echo/:resourceId") { request, _ in
            let contentType = request.headers.first { $0.key.lowercased() == "content-type" }?.value
            return try .success(
                RequestSnapshot(
                    method: request.method?.rawValue,
                    path: request.path,
                    parameters: request.parameters,
                    contentType: contentType,
                    body: request.body
                ))
        }
        return app
    }()

    static func main() async throws {}
}

private struct RequestSnapshot: Codable {
    let method: String?
    let path: String
    let parameters: [String: String]
    let contentType: String?
    let body: String?
}
