import ComposableArchitecture
import Dependencies

enum LastMainScreen: String, Equatable, Sendable {
    case map
    case admin
}

protocol LastMainScreenUseCaseProtocol: Sendable {
    func load() -> LastMainScreen?
    func save(_ screen: LastMainScreen?)
}

struct LastMainScreenUseCase: LastMainScreenUseCaseProtocol {
    @Dependency(UserDefaltsManagerKey.self) private var userDefaults

    func load() -> LastMainScreen? {
        userDefaults.lastMainScreen.flatMap(LastMainScreen.init(rawValue:))
    }

    func save(_ screen: LastMainScreen?) {
        userDefaults.saveLastMainScreen(screen?.rawValue)
    }
}

enum LastMainScreenUseCaseKey: DependencyKey {
    static let liveValue: any LastMainScreenUseCaseProtocol = LastMainScreenUseCase()
}
