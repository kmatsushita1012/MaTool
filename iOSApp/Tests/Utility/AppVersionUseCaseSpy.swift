@testable import iOSApp

struct AppVersionUseCaseSpy: AppVersionUseCaseProtocol {
    func currentVersion() -> String { "0.0.0" }
}
