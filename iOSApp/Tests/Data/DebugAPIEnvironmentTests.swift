import Testing
@testable import iOSApp

struct DebugAPIEnvironmentTests {
    @Test("環境の識別子はraw valueと一致する")
    func identifiersMatchRawValues() {
        #expect(DebugAPIEnvironment.allCases.map(\.id) == ["prod", "dev", "custom"])
    }

    @Test("本番環境と開発環境のURLを生成する")
    func builtInEnvironmentsBuildBaseURLs() {
        #expect(DebugAPIEnvironment.prod.baseURL(baseURL: "https://api.example.com", customStage: "ignored") == "https://api.example.com")
        #expect(DebugAPIEnvironment.dev.baseURL(baseURL: "https://api.example.com", customStage: "ignored") == "https://api.example.com/dev")
    }

    @Test("カスタム環境は前後のスラッシュを除いてURLを生成する")
    func customEnvironmentTrimsSlashes() {
        #expect(DebugAPIEnvironment.custom.baseURL(baseURL: "https://api.example.com", customStage: "//preview//") == "https://api.example.com/preview")
    }

    @Test("空のカスタム環境はベースURLを返す")
    func emptyCustomEnvironmentUsesBaseURL() {
        #expect(DebugAPIEnvironment.custom.baseURL(baseURL: "https://api.example.com", customStage: "///") == "https://api.example.com")
    }
}
