import Testing
@testable import iOSApp

struct DebugAPIEnvironmentModelTests {
    @Test("Debug API環境は保存可能なrawValueを識別子として公開する")
    func environmentCasesExposeStableIdentifiers() {
        #expect(DebugAPIEnvironment.allCases.map(\.rawValue) == ["prod", "dev", "custom"])
        #expect(DebugAPIEnvironment.allCases.map(\.id) == ["prod", "dev", "custom"])
    }
}
