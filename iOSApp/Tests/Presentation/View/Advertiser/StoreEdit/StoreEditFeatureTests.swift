import ComposableArchitecture
import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

struct StoreEditFeatureTests {
    @Test("新規店舗の必須項目を検証し、祭典未選択を報告する")
    @MainActor
    func validatesNewStoreForm() async {
        let spy = StoreDataFetcherSpy(stores: [], response: makeStore())
        let store = makeTestStore(initial: StoreEditFeature.State(festivals: [festival()]), fetcher: spy)

        await store.send(.saveTapped) {
            $0.alert = AlertFeature.error("店名を入力してください。")
        }
        await store.send(.binding(.set(\.name, " Shop "))) {
            $0.name = " Shop "
        }
        await store.send(.binding(.set(\.selectedFestivalId, nil))) {
            $0.selectedFestivalId = nil
        }
        await store.send(.saveTapped) {
            $0.isLoading = false
            $0.alert = AlertFeature.error("祭典を選択してください。")
        }
        #expect(await spy.calls().isEmpty)
        await store.finish()
    }

    @Test("新規店舗の入力を整形してCreate APIへ渡し応答を表示する")
    @MainActor
    func createsStoreWithNormalizedFields() async {
        let response = makeStore(name: "Market", address: "Address", description: "Description")
        let fetcher = StoreDataFetcherSpy(stores: [], response: response)
        var initial = StoreEditFeature.State(festivals: [festival()])
        initial.name = "  Market  "
        initial.address = " Address "
        initial.businessHours = " 10:00-18:00 "
        initial.description = " Description "
        let store = makeTestStore(initial: initial, fetcher: fetcher)

        await store.send(.saveTapped) { $0.isLoading = true }
        await store.receive(.saveReceived(.success(.created(response)))) {
            $0.isLoading = false
            $0.store = response
            $0.selectedFestivalId = response.festivalId
            $0.name = response.name
            $0.address = response.address ?? ""
            $0.businessHours = response.businessHours
            $0.description = response.description ?? ""
            $0.coordinate = response.coordinate
        }
        #expect(
            await fetcher.calls() == [
                .create(
                    festivalId: "festival", name: "Market", address: "Address", coordinate: nil,
                    businessHours: "10:00-18:00", description: "Description"
                )
            ])
        await store.finish()
    }

    @Test("既存店舗を更新し保存結果をフォームへ反映する")
    @MainActor
    func updatesExistingStore() async {
        let existing = makeStore()
        let response = makeStore(name: "Updated", address: "New address", description: "New description")
        let fetcher = StoreDataFetcherSpy(stores: [], response: response)
        var initial = StoreEditFeature.State(store: existing, festivals: [festival()])
        initial.name = " Updated "
        initial.address = " New address "
        initial.description = " New description "
        initial.businessHours = " 11:00-19:00 "
        let store = makeTestStore(initial: initial, fetcher: fetcher)
        store.exhaustivity = .off

        await store.send(.saveTapped) { $0.isLoading = true }
        await store.receive(.saveReceived(.success(.updated(response)))) {
            $0.isLoading = false
            $0.store = response
            $0.selectedFestivalId = response.festivalId
            $0.name = response.name
            $0.address = response.address ?? ""
            $0.businessHours = response.businessHours
            $0.description = response.description ?? ""
            $0.coordinate = response.coordinate
        }
        #expect(await fetcher.calls().last == .update(existing.id))
        await store.finish()
    }

    @Test("保存中の再操作を無視し、失敗時は理由を表示する")
    @MainActor
    func ignoresConcurrentSaveAndDisplaysFailure() async {
        var initial = StoreEditFeature.State(festivals: [festival()])
        initial.name = "Shop"
        initial.isLoading = true
        let store = makeTestStore(initial: initial)
        let error = AppError.be(.network("offline"))
        store.exhaustivity = .off

        await store.send(.saveTapped)
        await store.send(.saveReceived(.failure(error))) {
            $0.isLoading = false
            $0.alert = AlertFeature.error("保存に失敗しました。\n\(error.message)")
        }
        await store.send(.alert(.presented(.okTapped))) { $0.alert = nil }
        await store.finish()
    }

    @Test("店舗位置Pickerの選択と確定を編集フォームへ反映する")
    @MainActor
    func selectsStoreCoordinate() async {
        let festival = festival()
        let coordinate = Coordinate(latitude: 35.2, longitude: 139.4)
        let store = makeTestStore(initial: StoreEditFeature.State(festivals: [festival]))

        await store.send(.coordinateTapped) {
            $0.destination = .coordinate(
                MapCoordinatePickerFeature.State(
                    coordinate: nil, regionOrigin: festival.base, title: "店舗位置"
                ))
        }
        await store.send(.destination(.presented(.coordinate(.mapTapped(coordinate))))) {
            $0.destination = .coordinate(
                MapCoordinatePickerFeature.State(
                    coordinate: coordinate, regionOrigin: festival.base, title: "店舗位置"
                ))
        }
        await store.send(.destination(.presented(.coordinate(.doneTapped)))) {
            $0.coordinate = coordinate
            $0.destination = nil
        }
        #expect(store.state.coordinate == coordinate)
        await store.finish()
    }

    @Test("既存座標を保持し、Clear後のPicker確定では座標を消す")
    @MainActor
    func clearsStoreCoordinate() async {
        let existing = makeStore()
        var initial = StoreEditFeature.State(store: existing, festivals: [festival()])
        initial.coordinate = Coordinate(latitude: 35, longitude: 139)
        let store = makeTestStore(initial: initial)
        store.exhaustivity = .off

        await store.send(.coordinateTapped)
        #expect(store.state.destination?.coordinate?.coordinate == initial.coordinate)
        await store.send(.destination(.presented(.coordinate(.clearTapped))))
        await store.send(.destination(.presented(.coordinate(.doneTapped))))
        #expect(store.state.coordinate == nil)
        await store.send(.cancelTapped)
        await store.finish()
    }

    private func makeTestStore(
        initial: StoreEditFeature.State,
        fetcher: StoreDataFetcherSpy? = nil
    ) -> TestStore<StoreEditFeature.State, StoreEditFeature.Action> {
        let dataFetcher = fetcher ?? StoreDataFetcherSpy(stores: [], response: makeStore())
        return TestStore(initialState: initial) {
            StoreEditFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.advertiserStoreUsecase = AdvertiserStoreUsecase()
            $0[StoreDataFetcherKey.self] = dataFetcher
            $0.dismiss = DismissEffect {}
        }
    }

    private func festival() -> Festival {
        Festival(id: "festival", name: "Festival", subname: "Festival", base: Coordinate(latitude: 35, longitude: 139))
    }

    private func makeStore(
        name: String = "Shop", address: String? = nil, description: String? = nil
    ) -> AdvertiserStore {
        AdvertiserStore(
            id: "store", festivalId: "festival", ownerId: "owner",
            purchaseAccountToken: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: name, address: address, businessHours: "10:00-18:00", description: description
        )
    }
}
