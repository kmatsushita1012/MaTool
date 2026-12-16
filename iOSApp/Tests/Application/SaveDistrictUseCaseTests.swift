import ComposableArchitecture
import Dependencies
import Shared
import Testing
@testable import iOSApp

struct SaveDistrictUseCaseTests {
    @Test("基本情報更新ではサーバーレスポンスで地区を置換する")
    func savesServerResponse() async throws {
        let submitted = AppStateFixture.district(name: "Submitted")
        let saved = AppStateFixture.district(name: "Normalized")
        let spy = DistrictDataFetcherSpy(
            response: DistrictPack(district: saved, performances: [])
        )
        let state = Shared<AppState?>(value: AppStateFixture.state())
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[DistrictDataFetcherKey.self] = spy
        } operation: {
            SaveDistrictUseCase()
        }

        let result = try await useCase(district: submitted, appState: state)

        #expect(result == saved)
        #expect(state.wrappedValue?.district(id: "district")?.name == "Normalized")
        #expect(await spy.recordedCalls() == ["updateCore:district"])
    }

    @Test("非参加の保存結果は通常の町一覧と対象町の運行Stateから除外する")
    func deactivationRemovesDistrictAndOperationalState() async throws {
        let original = AppStateFixture.state()
        var appState = original
        appState.routeState = RouteState(
            route: AppStateFixture.route(), points: [], passages: []
        )
        let state = Shared<AppState?>(value: appState)
        var inactive = AppStateFixture.district()
        inactive.isActive = false
        let spy = DistrictDataFetcherSpy(
            response: DistrictPack(district: inactive, performances: [])
        )
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[DistrictDataFetcherKey.self] = spy
        } operation: {
            SaveDistrictUseCase()
        }

        _ = try await useCase(district: inactive, appState: state)

        #expect(state.wrappedValue?.festivalState.districts.isEmpty == true)
        #expect(state.wrappedValue?.districtState == nil)
        #expect(state.wrappedValue?.routeState == nil)
        #expect(state.wrappedValue?.districtLoadRequestId != appState.districtLoadRequestId)
        #expect(state.wrappedValue?.routeLoadRequestId != appState.routeLoadRequestId)
    }

    @Test("再参加の保存結果は通常の町一覧へ戻す")
    func reactivationUpsertsDistrict() async throws {
        let inactiveState = AppStateFixture.state(districts: [], selectedDistrictId: nil)
        let state = Shared<AppState?>(value: inactiveState)
        let active = AppStateFixture.district()
        let spy = DistrictDataFetcherSpy(
            response: DistrictPack(district: active, performances: [])
        )
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[DistrictDataFetcherKey.self] = spy
        } operation: {
            SaveDistrictUseCase()
        }

        _ = try await useCase(district: active, appState: state)

        #expect(state.wrappedValue?.festivalState.districts == [active])
    }

    @Test("不一致の祭典レスポンスではローカルの地区を維持する")
    func wrongFestivalDoesNotMutate() async throws {
        let foreign = District(id: "district", name: "Foreign", festivalId: "another")
        let spy = DistrictDataFetcherSpy(
            response: DistrictPack(district: foreign, performances: [])
        )
        let original = AppStateFixture.state()
        let state = Shared<AppState?>(value: original)
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[DistrictDataFetcherKey.self] = spy
        } operation: {
            SaveDistrictUseCase()
        }

        _ = try await useCase(district: AppStateFixture.district(), appState: state)

        #expect(state.wrappedValue == original)
    }

    @Test("通信失敗時にローカルの編集状態を壊さない")
    func failureKeepsLocalState() async {
        let original = AppStateFixture.state()
        let state = Shared<AppState?>(value: original)
        let spy = DistrictDataFetcherSpy(
            response: DistrictPack(district: AppStateFixture.district(), performances: []),
            shouldFail: true
        )
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[DistrictDataFetcherKey.self] = spy
        } operation: {
            SaveDistrictUseCase()
        }

        await #expect(throws: FetcherTestError.failed) {
            try await useCase(district: AppStateFixture.district(), appState: state)
        }
        #expect(state.wrappedValue == original)
    }
}
