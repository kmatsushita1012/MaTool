#if DEBUG
    import Dependencies
    import Testing
    @testable import iOSApp

    struct DebugAPISettingsUseCaseTests {
        @Test("デバッグAPI環境をUserDefaultsへ保存して読み戻す")
        func persistsDebugAPISettings() {
            let defaults = DefaultUserDefaultsSpy()
            let useCase = withDependencies {
                $0[UserDefaltsManagerKey.self] = defaults
            } operation: {
                DebugAPISettingsUseCase()
            }

            useCase.saveDebugAPIEnvironment(.custom)
            useCase.saveDebugAPICustomStage("preview")

            #expect(useCase.debugAPIEnvironment() == .custom)
            #expect(useCase.debugAPICustomStage() == "preview")
            #expect(defaults.calls == ["saveDebugAPIEnvironment", "saveDebugAPICustomStage"])
        }
    }
#endif
