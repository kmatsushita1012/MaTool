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

    @Test("資格未確認・有効時はAdMobを表示せず、確認済み資格なしだけ許可する")
    func gatesAdMobBySponsorshipEntitlement() async {
        let manager = AdManagerSpy(isEnabled: true)
        let useCase = withDependencies {
            $0[AdManagerKey.self] = manager
        } operation: {
            PublicMapBannerAdUseCase()
        }

        #expect(!useCase.canShow(isAdSuppressed: true))
        #expect(useCase.canShow(isAdSuppressed: false))
        #expect(await manager.calls.isEmpty)
    }
}
