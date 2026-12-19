import ComposableArchitecture
import Shared
import Testing
@testable import iOSApp

struct EditionListFeatureTests {
    @Test("一覧取得失敗を保持し、取得済みの再表示では重複取得しない")
    @MainActor
    func listFailureAndLoadedGuard() async {
        let edition = edition(id: "current", year: 2026)
        let error = AppError.be(.network("offline"))
        let spy = makeSpy(
            list: .init(editions: [edition], activeEditionId: edition.id),
            pack: EditionPack(edition: edition, periods: []))
        var initial = EditionListFeature.State(festivalID: "festival")
        initial.hasLoaded = true
        let store = TestStore(initialState: initial) {
            EditionListFeature()
        } withDependencies: {
            $0[EditionDataFetcherKey.self] = spy
            $0.editionUseCase = EditionUseCase()
        }
        store.exhaustivity = .off

        await store.send(.onAppear)
        #expect(await spy.calls().isEmpty)
        await store.send(.listReceived(.failure(error))) {
            $0.isLoading = false
            $0.hasLoadError = true
            $0.alert = AlertFeature.error("年度一覧を取得できませんでした。\n\(error.message)")
        }
        #expect(store.state.hasLoadError)
        await store.finish()
    }

    @Test("重複年度とコピー元なしを検出し、作成確認の取消を処理する")
    @MainActor
    func creationValidationAndCancellation() async {
        let current = edition(id: "current", year: 2026)
        var initial = EditionListFeature.State(festivalID: "festival")
        initial.editions = [current]
        initial.newEditionYearText = "2026"
        initial.isCreationAlertPresented = true
        let spy = makeSpy(
            list: .init(editions: [current], activeEditionId: current.id),
            pack: EditionPack(edition: current, periods: []))
        let store = TestStore(initialState: initial) {
            EditionListFeature()
        } withDependencies: {
            $0[EditionDataFetcherKey.self] = spy
            $0.editionUseCase = EditionUseCase()
        }
        store.exhaustivity = .off

        await store.send(.createConfirmed) {
            $0.isCreationAlertPresented = false
            $0.alert = AlertFeature.error("2026年度はすでに登録されています。")
        }
        await store.send(.alert(.presented(.okTapped))) {
            $0.alert = nil
            $0.pendingActivationEditionID = nil
        }

        var noSource = EditionListFeature.State(festivalID: "festival")
        noSource.newEditionYearText = "2027"
        noSource.isCreationAlertPresented = true
        let emptyStore = TestStore(initialState: noSource) {
            EditionListFeature()
        } withDependencies: {
            $0[EditionDataFetcherKey.self] = spy
            $0.editionUseCase = EditionUseCase()
        }
        await emptyStore.send(.autoCreateTapped) {
            $0.isCreationAlertPresented = false
            $0.alert = AlertFeature.error("コピー元となる年度がありません。")
        }

        var cancelling = EditionListFeature.State(festivalID: "festival")
        cancelling.isCreationAlertPresented = true
        let cancelStore = TestStore(initialState: cancelling) {
            EditionListFeature()
        }
        await cancelStore.send(.createCancelled) {
            $0.isCreationAlertPresented = false
        }
        #expect(await spy.calls().isEmpty)
        await store.finish()
        await emptyStore.finish()
        await cancelStore.finish()
    }

    @Test("自動作成後に確認すると年度を有効化し一覧を再取得する")
    @MainActor
    func autoCreationCanActivateTheNewEdition() async {
        let source = edition(id: "source", year: 2026)
        let target = edition(id: "target", year: 2027)
        let sourcePeriod = Period(
            id: "source-period", editionId: source.id, title: "昼",
            date: SimpleDate(year: 2026, month: 10, day: 11),
            start: SimpleTime(hour: 9, minute: 0), end: SimpleTime(hour: 12, minute: 0)
        )
        let targetPeriod = Period(
            id: "target-period", editionId: target.id, title: "昼",
            date: SimpleDate(year: 2027, month: 10, day: 10),
            start: sourcePeriod.start, end: sourcePeriod.end
        )
        let updatedPack = EditionPack(edition: target, periods: [targetPeriod])
        let fetcher = EditionDataFetcherSpy(
            list: .init(editions: [target, source], activeEditionId: target.id),
            pack: EditionPack(edition: source, periods: [sourcePeriod]),
            activeEdition: ActiveEdition(festivalId: "festival", editionId: target.id),
            createdPack: EditionPack(edition: target, periods: []),
            updatedPack: updatedPack
        )
        let active = ActiveEdition(festivalId: "festival", editionId: target.id)
        let autoCreate = AutoCreateEditionUseCaseSpy(result: .success(updatedPack))
        let activate = ActivateEditionUseCaseSpy(
            response: EditionActivationResult(activeEdition: active, appStateReloadError: nil)
        )
        var initial = EditionListFeature.State(festivalID: "festival")
        initial.editions = [source]
        initial.activeEditionID = source.id
        initial.newEditionYearText = "2027"
        let store = TestStore(initialState: initial) {
            EditionListFeature()
        } withDependencies: {
            $0[EditionDataFetcherKey.self] = fetcher
            $0.editionUseCase = EditionUseCase()
            $0[ActivateEditionUseCaseKey.self] = activate
            $0[AutoCreateEditionUseCaseKey.self] = autoCreate
        }
        store.exhaustivity = .off

        await store.send(.autoCreateTapped) { $0.isCreating = true }
        await store.receive(.autoCreationReceived(.success(updatedPack))) {
            $0.isCreating = false
            $0.editions = [target, source]
            $0.pendingActivationEditionID = target.id
            $0.alert = AlertFeature.confirmation(
                title: "年度と日程を作成しました", message: "2027年度を有効にしますか？",
                confirmTitle: "有効にする", cancelTitle: "キャンセル"
            )
        }
        await store.send(.alert(.presented(.confirmTapped))) {
            $0.pendingActivationEditionID = nil
            $0.alert = nil
            $0.isActivating = true
        }
        await store.receive(
            .activationReceived(
                .success(
                    EditionActivationResult(activeEdition: active, appStateReloadError: nil)
                ))
        ) {
            $0.isActivating = false
            $0.activeEditionID = target.id
            $0.isLoading = true
            $0.alert = AlertFeature.success("有効な年度に合わせて起動データを更新しました。")
        }
        await store.receive(.listReceived(.success(.init(editions: [target, source], activeEditionId: target.id)))) {
            $0.isLoading = false
            $0.hasLoaded = true
            $0.hasLoadError = false
            $0.editions = [target, source]
            $0.activeEditionID = target.id
        }

        let calls = await fetcher.calls()
        #expect(calls == [.fetchList("festival")])
        #expect(await autoCreate.calls() == [.init(sourceEdition: source, targetYear: 2027)])
        #expect(await activate.calls() == [.init(festivalID: "festival", editionID: target.id)])
        await store.finish()
    }

    @Test("自動作成失敗と年度有効化失敗を別々のエラーとして扱う")
    @MainActor
    func autoCreationAndActivationFailuresAreVisible() async {
        let error = AppError.be(.network("offline"))
        var state = EditionListFeature.State(festivalID: "festival")
        state.isCreating = true
        let autoStore = TestStore(initialState: state) {
            EditionListFeature()
        }
        await autoStore.send(.autoCreationReceived(.failure(error))) {
            $0.isCreating = false
            $0.alert = AlertFeature.error("日程を自動作成できませんでした。\n\(error.message)")
        }

        var activationState = EditionListFeature.State(festivalID: "festival")
        activationState.isActivating = true
        let activationStore = TestStore(initialState: activationState) {
            EditionListFeature()
        }
        await activationStore.send(.activationReceived(.failure(error))) {
            $0.isActivating = false
            $0.alert = AlertFeature.error("有効化に失敗しました。\n\(error.message)")
        }
        await autoStore.finish()
        await activationStore.finish()
    }

    @Test("一覧でEditionと有効年度を取得して新しい順に表示する")
    @MainActor
    func loadsEditionsAndActiveEdition() async {
        let current = edition(id: "current", year: 2026)
        let archive = edition(id: "archive", year: 2025)
        let response = EditionListResponse(editions: [archive, current], activeEditionId: current.id)
        let spy = makeSpy(list: response, pack: EditionPack(edition: current, periods: []))
        let store = TestStore(initialState: EditionListFeature.State(festivalID: "festival")) {
            EditionListFeature()
        } withDependencies: {
            $0[EditionDataFetcherKey.self] = spy
            $0.editionUseCase = EditionUseCase()
        }

        await store.send(.onAppear) { $0.isLoading = true }
        await store.receive(.listReceived(.success(response))) {
            $0.isLoading = false
            $0.hasLoaded = true
            $0.editions = [current, archive]
            $0.activeEditionID = current.id
        }
        #expect(await spy.calls() == [.fetchList("festival")])
        await store.finish()
    }

    @Test("年度を選ぶとEditionEditを開き有効状態を渡す")
    @MainActor
    func selectsEditionForEditing() async {
        let current = edition(id: "current", year: 2026)
        let archive = edition(id: "archive", year: 2025)
        var state = EditionListFeature.State(festivalID: "festival")
        state.editions = [current, archive]
        state.activeEditionID = current.id
        let spy = makeSpy(
            list: .init(editions: state.editions, activeEditionId: current.id),
            pack: EditionPack(edition: archive, periods: []))
        let store = TestStore(initialState: state) {
            EditionListFeature()
        } withDependencies: {
            $0[EditionDataFetcherKey.self] = spy
            $0.editionUseCase = EditionUseCase()
        }
        store.exhaustivity = .off

        await store.send(.editionTapped(archive))
        #expect(store.state.destination?.edit?.edition == archive)
        #expect(store.state.destination?.edit?.activeEditionID == current.id)
        await store.finish()
    }

    @Test("年度作成後は有効化せずEditionEditを開く")
    @MainActor
    func creationOpensEditorWithoutActivatingEdition() async {
        let currentEdition = edition(id: "current", year: 2026)
        let newEdition = edition(id: "new", year: 2027)
        let pack = EditionPack(edition: newEdition, periods: [])
        var initialState = EditionListFeature.State(festivalID: "festival")
        initialState.editions = [currentEdition]
        initialState.hasLoaded = true
        let spy = makeSpy(list: .init(editions: [currentEdition], activeEditionId: nil), pack: pack)
        let store = TestStore(initialState: initialState) {
            EditionListFeature()
        } withDependencies: {
            $0[EditionDataFetcherKey.self] = spy
            $0.editionUseCase = EditionUseCase()
        }
        store.exhaustivity = .off

        await store.send(.addEditionTapped) {
            $0.isCreationAlertPresented = true
            $0.newEditionYearText = "2027"
        }
        await store.send(.createConfirmed) {
            $0.isCreationAlertPresented = false
            $0.isCreating = true
        }
        await store.receive(.creationReceived(.success(pack)))
        #expect(store.state.destination?.edit?.edition == newEdition)
        #expect(store.state.activeEditionID == nil)
        #expect(await spy.calls() == [.create("festival", 2027)])
        await store.finish()
    }

    @Test("年度入力が整数でない場合は作成APIを呼ばない")
    @MainActor
    func invalidYearDoesNotCreateEdition() async {
        let pack = EditionPack(edition: edition(id: "new", year: 2027), periods: [])
        let spy = makeSpy(list: .init(editions: [], activeEditionId: nil), pack: pack)
        var initialState = EditionListFeature.State(festivalID: "festival")
        initialState.isCreationAlertPresented = true
        initialState.newEditionYearText = "20,26"
        let store = TestStore(initialState: initialState) {
            EditionListFeature()
        } withDependencies: {
            $0[EditionDataFetcherKey.self] = spy
            $0.editionUseCase = EditionUseCase()
        }
        store.exhaustivity = .off

        await store.send(.createConfirmed) {
            $0.isCreationAlertPresented = false
            $0.alert = AlertFeature.error("年度は1以上の整数で入力してください。")
        }
        #expect(await spy.calls().isEmpty)
        await store.finish()
    }

    @Test("Edition有効化後は一覧だけを再取得する")
    @MainActor
    func activationRefreshesEditionList() async {
        let current = edition(id: "current", year: 2026)
        let next = edition(id: "next", year: 2027)
        let active = ActiveEdition(festivalId: "festival", editionId: next.id)
        let pack = EditionPack(edition: next, periods: [])
        let result = EditionActivationResult(activeEdition: active, appStateReloadError: nil)
        let response = EditionListResponse(editions: [next, current], activeEditionId: next.id)
        let editionFetcher = makeSpy(list: response, pack: pack)
        var initialState = EditionListFeature.State(festivalID: "festival")
        initialState.destination = .edit(
            EditionEditFeature.State(
                festivalID: "festival",
                pack: pack,
                activeEditionID: current.id
            ))
        let store = TestStore(initialState: initialState) {
            EditionListFeature()
        } withDependencies: {
            $0[EditionDataFetcherKey.self] = editionFetcher
            $0.editionUseCase = EditionUseCase()
        }
        store.exhaustivity = .off

        await store.send(.destination(.presented(.edit(.activationReceived(.success(result))))))
        await store.receive(.listReceived(.success(response)))

        #expect(store.state.activeEditionID == next.id)
        #expect(store.state.destination?.edit?.activeEditionID == next.id)
        #expect(await editionFetcher.calls() == [.fetchList("festival")])
        await store.finish()
    }

    @Test("年度削除後は編集先を閉じて一覧と有効年度を再取得する")
    @MainActor
    func deletionDismissesEditorAndRefreshesList() async {
        let deleted = edition(id: "deleted", year: 2026)
        let remaining = edition(id: "remaining", year: 2025)
        let response = EditionListResponse(editions: [remaining], activeEditionId: nil)
        let fetcher = makeSpy(
            list: response,
            pack: EditionPack(edition: deleted, periods: [])
        )
        var initial = EditionListFeature.State(festivalID: "festival")
        initial.editions = [deleted, remaining]
        initial.activeEditionID = deleted.id
        initial.destination = .edit(
            EditionEditFeature.State(
                festivalID: "festival",
                pack: EditionPack(edition: deleted, periods: []),
                activeEditionID: deleted.id
            ))
        let store = TestStore(initialState: initial) {
            EditionListFeature()
        } withDependencies: {
            $0[EditionDataFetcherKey.self] = fetcher
            $0.editionUseCase = EditionUseCase()
        }
        store.exhaustivity = .off
        let result = EditionDeletionResult(wasActive: true, appStateReloadError: nil)

        await store.send(.destination(.presented(.edit(.deleteReceived(.success(result)))))) {
            $0.destination = nil
            $0.editions = [remaining]
            $0.activeEditionID = nil
            $0.isLoading = true
        }
        await store.receive(.listReceived(.success(response))) {
            $0.isLoading = false
            $0.hasLoaded = true
            $0.editions = [remaining]
            $0.activeEditionID = nil
        }

        #expect(await fetcher.calls() == [.fetchList("festival")])
        await store.finish()
    }

    private func makeSpy(list: EditionListResponse, pack: EditionPack) -> EditionDataFetcherSpy {
        EditionDataFetcherSpy(
            list: list,
            pack: pack,
            activeEdition: ActiveEdition(festivalId: "festival", editionId: pack.edition.id)
        )
    }

    private func edition(id: Edition.ID, year: Int) -> Edition {
        Edition(id: id, festivalId: "festival", year: year)
    }
}
