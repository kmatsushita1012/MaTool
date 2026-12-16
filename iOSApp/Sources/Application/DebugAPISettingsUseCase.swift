#if DEBUG
    import Dependencies

    enum DebugAPISettingsUseCaseKey: DependencyKey {
        static let liveValue: any DebugAPISettingsUseCaseProtocol = DebugAPISettingsUseCase()
    }

    extension DependencyValues {
        var debugAPISettingsUseCase: any DebugAPISettingsUseCaseProtocol {
            get { self[DebugAPISettingsUseCaseKey.self] }
            set { self[DebugAPISettingsUseCaseKey.self] = newValue }
        }
    }

    protocol DebugAPISettingsUseCaseProtocol: Sendable {
        func debugAPIEnvironment() -> DebugAPIEnvironment?
        func debugAPICustomStage() -> String?
        func saveDebugAPIEnvironment(_ value: DebugAPIEnvironment?)
        func saveDebugAPICustomStage(_ value: String?)
    }

    struct DebugAPISettingsUseCase: DebugAPISettingsUseCaseProtocol {
        @Dependency(UserDefaltsManagerKey.self) private var userDefaultsManager

        func debugAPIEnvironment() -> DebugAPIEnvironment? {
            userDefaultsManager.debugAPIEnvironment
        }

        func debugAPICustomStage() -> String? {
            userDefaultsManager.debugAPICustomStage
        }

        func saveDebugAPIEnvironment(_ value: DebugAPIEnvironment?) {
            userDefaultsManager.saveDebugAPIEnvironment(value)
        }

        func saveDebugAPICustomStage(_ value: String?) {
            userDefaultsManager.saveDebugAPICustomStage(value)
        }
    }
#endif
