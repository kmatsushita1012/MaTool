import ComposableArchitecture
import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct FetchLocationUseCaseTests {
    @Test("取得した現在地一覧は地区単位の最新情報に置換する")
    func replacesLocationCacheWithServerResults() async throws {
        let first = FloatLocation(
            id: "before", districtId: "district",
            coordinate: Coordinate(latitude: 35, longitude: 139),
            timestamp: Date(timeIntervalSince1970: 100)
        )
        let newer = FloatLocation(
            id: "after", districtId: "district",
            coordinate: Coordinate(latitude: 36, longitude: 140),
            timestamp: Date(timeIntervalSince1970: 200)
        )
        let spy = LocationDataFetcherSpy(response: newer, list: [newer, first])
        let state = Shared<AppState?>(value: AppStateFixture.state(locations: [first]))
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[LocationDataFetcherKey.self] = spy
        } operation: {
            FetchLocationUseCase()
        }

        let result = try await useCase(festivalId: "festival", appState: state)

        #expect(result == [newer, first])
        #expect(state.wrappedValue?.festivalState.floatLocations.map(\.id) == ["after"])
        #expect(await spy.recordedCalls() == ["fetchAll:festival"])
    }

    @Test("明示更新はキャッシュ迂回のFetcherを使いAppStateを置換する")
    func refreshUsesUncachedFetcherAndReplacesAppState() async throws {
        let location = FloatLocation(
            id: "fresh", districtId: "district",
            coordinate: Coordinate(latitude: 36, longitude: 140)
        )
        let spy = LocationDataFetcherSpy(response: location, list: [location])
        let state = Shared<AppState?>(value: AppStateFixture.state())
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[LocationDataFetcherKey.self] = spy
        } operation: {
            FetchLocationUseCase()
        }

        #expect(try await useCase.refresh(festivalId: "festival", appState: state) == [location])
        #expect(state.wrappedValue?.festivalState.floatLocations == [location])
        #expect(await spy.recordedCalls() == ["refreshAll:festival"])
    }

    @Test("別祭典の応答で現在のAppStateを上書きしない")
    func doesNotChangeAnotherFestival() async throws {
        let location = FloatLocation(
            id: "foreign", districtId: "district",
            coordinate: Coordinate(latitude: 35, longitude: 139)
        )
        let spy = LocationDataFetcherSpy(response: location, list: [location])
        let original = AppStateFixture.state()
        let state = Shared<AppState?>(value: original)
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[LocationDataFetcherKey.self] = spy
        } operation: {
            FetchLocationUseCase()
        }

        #expect(try await useCase(festivalId: "unrelated", appState: state) == [location])
        #expect(state.wrappedValue == original)
    }

    @Test("通信エラー時に既存の位置情報を消去しない")
    func failurePreservesState() async {
        let location = FloatLocation(
            id: "cached", districtId: "district",
            coordinate: Coordinate(latitude: 35, longitude: 139)
        )
        let original = AppStateFixture.state(locations: [location])
        let state = Shared<AppState?>(value: original)
        let spy = LocationDataFetcherSpy(response: location, shouldFail: true)
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[LocationDataFetcherKey.self] = spy
        } operation: {
            FetchLocationUseCase()
        }

        await #expect(throws: FetcherTestError.failed) {
            try await useCase(festivalId: "festival", appState: state)
        }
        #expect(state.wrappedValue?.festivalState.floatLocations == original.festivalState.floatLocations)
    }

    @Test("状態がnilならサーバー応答だけ返し復元しない")
    func nilStateIsNotRecreated() async throws {
        let location = FloatLocation(
            id: "loc", districtId: "district",
            coordinate: Coordinate(latitude: 35, longitude: 139)
        )
        let state = Shared<AppState?>(value: nil)
        let spy = LocationDataFetcherSpy(response: location, list: [location])
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[LocationDataFetcherKey.self] = spy
        } operation: {
            FetchLocationUseCase()
        }

        #expect(try await useCase(festivalId: "festival", appState: state) == [location])
        #expect(state.wrappedValue == nil)
    }

    @Test("先に開始した一覧応答が後から届いても新しい一覧を消さない")
    func ignoresOlderOverlappingListResponse() async throws {
        let newer = FloatLocation(
            id: "newer", districtId: "district",
            coordinate: Coordinate(latitude: 36, longitude: 140),
            timestamp: Date(timeIntervalSince1970: 200)
        )
        let spy = ControlledLocationDataFetcherSpy(
            fetchResponses: [[], [newer]], updateResponse: newer
        )
        let state = Shared<AppState?>(value: AppStateFixture.state())
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[LocationDataFetcherKey.self] = spy
        } operation: {
            FetchLocationUseCase()
        }
        let firstRequest = Task { try await useCase(festivalId: "festival", appState: state) }
        await spy.waitForFetchCount(1)
        let secondRequest = Task { try await useCase(festivalId: "festival", appState: state) }
        await spy.waitForFetchCount(2)

        await spy.completeFetch(at: 1)
        #expect(try await secondRequest.value == [newer])
        #expect(state.wrappedValue?.festivalState.floatLocations == [newer])

        await spy.completeFetch(at: 0)
        let firstResult = try await firstRequest.value
        #expect(firstResult.isEmpty)
        #expect(state.wrappedValue?.festivalState.floatLocations == [newer])
    }

    @Test("祭典が同じでもAppStateのセッションが切り替わった後の応答は破棄する")
    func discardsResponseAfterSessionChanges() async throws {
        let oldLocation = FloatLocation(
            id: "old", districtId: "district",
            coordinate: Coordinate(latitude: 35, longitude: 139),
            timestamp: Date(timeIntervalSince1970: 100)
        )
        let currentLocation = FloatLocation(
            id: "current", districtId: "district",
            coordinate: Coordinate(latitude: 36, longitude: 140),
            timestamp: Date(timeIntervalSince1970: 200)
        )
        let original = AppStateFixture.state(locations: [oldLocation])
        let replacement = AppStateFixture.state(locations: [currentLocation])
        let state = Shared<AppState?>(value: original)
        let spy = ControlledLocationDataFetcherSpy(
            fetchResponses: [[oldLocation]], updateResponse: oldLocation
        )
        let useCase = withDependencies {
            $0.installTestSpies()
            $0[LocationDataFetcherKey.self] = spy
        } operation: {
            FetchLocationUseCase()
        }
        let request = Task { try await useCase(festivalId: "festival", appState: state) }
        await spy.waitForFetchCount(1)

        state.withLock { $0 = replacement }
        await spy.completeFetch(at: 0)

        #expect(try await request.value == [oldLocation])
        #expect(state.wrappedValue == replacement)
    }

    @Test("配信停止後に遅れて届いた一覧応答は位置を復活させない")
    func ignoresListResponseAfterLocationWasStopped() async throws {
        let location = FloatLocation(
            id: "location", districtId: "district",
            coordinate: Coordinate(latitude: 35, longitude: 139),
            timestamp: Date(timeIntervalSince1970: 100)
        )
        let spy = ControlledLocationDataFetcherSpy(
            fetchResponses: [[location]], updateResponse: location
        )
        let state = Shared<AppState?>(value: AppStateFixture.state(locations: [location]))
        let useCases = withDependencies {
            $0.installTestSpies()
            $0[LocationDataFetcherKey.self] = spy
        } operation: {
            (FetchLocationUseCase(), DeleteLocationUseCase())
        }
        let fetch = Task { try await useCases.0(festivalId: "festival", appState: state) }
        await spy.waitForFetchCount(1)

        try await useCases.1(districtId: "district", appState: state)
        #expect(state.wrappedValue?.festivalState.floatLocations.isEmpty == true)
        await spy.completeFetch(at: 0)
        #expect(try await fetch.value == [location])
        #expect(state.wrappedValue?.festivalState.floatLocations.isEmpty == true)
        #expect(await spy.recordedCalls() == ["fetchAll:festival", "delete:district"])
    }

    @Test("単体位置の保存後に古い完全一覧が届いても新しい位置を維持する")
    func ignoresListResponseAfterLocationWasUpdated() async throws {
        let old = FloatLocation(
            id: "old", districtId: "district",
            coordinate: Coordinate(latitude: 35, longitude: 139),
            timestamp: Date(timeIntervalSince1970: 100)
        )
        let newer = FloatLocation(
            id: "newer", districtId: "district",
            coordinate: Coordinate(latitude: 36, longitude: 140),
            timestamp: Date(timeIntervalSince1970: 200)
        )
        let spy = ControlledLocationDataFetcherSpy(
            fetchResponses: [[old]], updateResponse: newer
        )
        let state = Shared<AppState?>(value: AppStateFixture.state(locations: [old]))
        let useCases = withDependencies {
            $0.installTestSpies()
            $0[LocationDataFetcherKey.self] = spy
        } operation: {
            (FetchLocationUseCase(), SaveLocationUseCase())
        }
        let fetch = Task { try await useCases.0(festivalId: "festival", appState: state) }
        await spy.waitForFetchCount(1)

        #expect(try await useCases.1(newer, appState: state) == newer)
        await spy.completeFetch(at: 0)
        #expect(try await fetch.value == [old])
        #expect(state.wrappedValue?.festivalState.floatLocations == [newer])
    }
}
