import Testing
@testable import iOSApp

struct DebugAPIEnvironmentTests {
    @Test("prodは設定済みのAPI URLを変更しない")
    func productionKeepsBaseURL() {
        #expect(
            DebugAPIEnvironment.prod.baseURL(baseURL: "https://api.example", customStage: "preview")
                == "https://api.example")
    }

    @Test("devはAPI URLへdevステージを付ける")
    func developmentAddsStage() {
        #expect(
            DebugAPIEnvironment.dev.baseURL(baseURL: "https://api.example", customStage: "")
                == "https://api.example/dev")
    }

    @Test("customは前後のスラッシュを除去し、空ならbase URLを返す")
    func customStageIsNormalized() {
        #expect(
            DebugAPIEnvironment.custom.baseURL(baseURL: "https://api.example", customStage: "/preview/")
                == "https://api.example/preview")
        #expect(
            DebugAPIEnvironment.custom.baseURL(baseURL: "https://api.example", customStage: "") == "https://api.example"
        )
    }
}
