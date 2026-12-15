import Dependencies

enum AppVersionUseCaseKey: DependencyKey {
    static let liveValue: any AppVersionUseCaseProtocol = AppVersionUseCase()
}

extension DependencyValues {
    var appVersionUseCase: any AppVersionUseCaseProtocol {
        get { self[AppVersionUseCaseKey.self] }
        set { self[AppVersionUseCaseKey.self] = newValue }
    }
}

protocol AppVersionUseCaseProtocol: Sendable {
    func currentVersion() -> String
}

struct AppVersionUseCase: AppVersionUseCaseProtocol {
    @Dependency(AppStatusClientKey.self) private var appStatusClient

    func currentVersion() -> String {
        appStatusClient.currentVersion()
    }
}
