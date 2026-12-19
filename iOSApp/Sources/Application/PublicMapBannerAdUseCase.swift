import Dependencies

enum PublicMapBannerAdUseCaseKey: DependencyKey {
    static let liveValue: any PublicMapBannerAdUseCaseProtocol = PublicMapBannerAdUseCase()
}

extension DependencyValues {
    var publicMapBannerAdUseCase: any PublicMapBannerAdUseCaseProtocol {
        get { self[PublicMapBannerAdUseCaseKey.self] }
        set { self[PublicMapBannerAdUseCaseKey.self] = newValue }
    }
}

protocol PublicMapBannerAdUseCaseProtocol: Sendable {
    var isEnabled: Bool { get }
    func canShow(isAdSuppressed: Bool) -> Bool
    @MainActor func configureIfNeeded()
}

struct PublicMapBannerAdUseCase: PublicMapBannerAdUseCaseProtocol {
    @Dependency(AdManagerKey.self) private var adManager

    var isEnabled: Bool {
        adManager.isEnabled
    }

    func canShow(isAdSuppressed: Bool) -> Bool {
        !isAdSuppressed && isEnabled
    }

    @MainActor
    func configureIfNeeded() {
        adManager.configureIfNeeded()
    }
}
