import Dependencies
import Foundation
import Testing
@testable import iOSApp

struct LastMainScreenUseCaseTests {
    @Test("前回の主要画面を保存して読み込める")
    func savesAndLoadsMainScreen() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let manager = UserDefaltsManager(defaults: defaults)

        withDependencies {
            $0.installTestSpies()
            $0[UserDefaltsManagerKey.self] = manager
        } operation: {
            let useCase = LastMainScreenUseCase()

            useCase.save(.admin)
            #expect(useCase.load() == .admin)

            useCase.save(.map)
            #expect(useCase.load() == .map)

            useCase.save(nil)
            #expect(useCase.load() == nil)
        }
    }

    @Test("未定義の値は画面記録なしとして扱う")
    func ignoresUnknownStoredValue() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set("unknown", forKey: "lastMainScreen")
        let manager = UserDefaltsManager(defaults: defaults)

        withDependencies {
            $0.installTestSpies()
            $0[UserDefaltsManagerKey.self] = manager
        } operation: {
            #expect(LastMainScreenUseCase().load() == nil)
        }
    }
}
