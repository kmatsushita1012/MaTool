import Dependencies
import Testing
@testable import iOSApp

struct PublicMapBannerAdUseCaseTests {
    @Test("広告SDKの有効状態を返し、設定をData依存へ委譲する")
    func exposesBannerAdAvailabilityAndConfiguresManager() async {
        let manager = AdManagerSpy()
        let useCase = withDependencies {
            $0[AdManagerKey.self] = manager
        } operation: {
            PublicMapBannerAdUseCase()
        }

        #expect(!useCase.isEnabled)
        await useCase.configureIfNeeded()
        #expect(await manager.calls == ["configure"])
    }
}
