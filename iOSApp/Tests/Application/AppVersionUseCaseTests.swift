import Dependencies
import Testing
@testable import iOSApp

struct AppVersionUseCaseTests {
    @Test("現在のアプリバージョンをAppStatusClientへ委譲する")
    func delegatesVersionLookup() {
        let useCase = withDependencies {
            $0[AppStatusClientKey.self] = AppStatusClientSpy()
        } operation: {
            AppVersionUseCase()
        }

        #expect(useCase.currentVersion() == "0.0.0")
    }
}
