import ComposableArchitecture
import Shared
import Testing
@testable import iOSApp

struct EditionEditFeatureTests {
    @Test("読込済み年度に日程を追加し、閉じる操作で親画面へ戻る")
    @MainActor
    func addsPeriodAndDismisses() async {
        let edition = edition()
        let store = TestStore(
            initialState: EditionEditFeature.State(
                festivalID: edition.festivalId,
                pack: EditionPack(edition: edition, periods: []),
                activeEditionID: nil
            )
        ) {
            EditionEditFeature()
        } withDependencies: {
            $0.installTestSpies()
            $0.dismiss = DismissEffect {}
        }
        store.exhaustivity = .off

        await store.send(.addPeriodTapped)
        #expect(store.state.periodEditor?.period.editionId == edition.id)
        #expect(store.state.periodEditor?.period.title == "")
        await store.send(.closeTapped)
        await store.finish()
    }

    @Test("パック読込成功と有効化後の再取得失敗を状態へ反映する")
    @MainActor
    func packSuccessAndActivationReloadFailure() async {
        let edition = edition()
        let period = period(id: "loaded", edition: edition)
        let pack = EditionPack(edition: edition, periods: [period])
        let store = TestStore(
            initialState: EditionEditFeature.State(
                festivalID: edition.festivalId, edition: edition, activeEditionID: nil
            )
        ) {
            EditionEditFeature()
        }
        await store.send(.packReceived(.success(pack))) {
            $0.isLoading = false
            $0.hasLoaded = true
            $0.hasLoadError = false
            $0.periods = [period]
            $0.serverPeriods = [period]
        }

        let reloadError = AppError.be(.network("offline"))
        let active = ActiveEdition(festivalId: edition.festivalId, editionId: edition.id)
        await store.send(
            .activationReceived(
                .success(
                    EditionActivationResult(
                        activeEdition: active, appStateReloadError: reloadError
                    )))
        ) {
            $0.isActivating = false
            $0.activeEditionID = edition.id
            $0.alert = AlertFeature.error(
                "年度は切り替わりましたが、起動データを再取得できませんでした。\n\(reloadError.message)"
            )
        }
        await store.send(.activationReceived(.failure(reloadError))) {
            $0.isActivating = false
            $0.alert = AlertFeature.error("有効化に失敗しました。\n\(reloadError.message)")
        }
        await store.send(.serverSnapshotReceived(.failure(reloadError)))
        await store.finish()
    }

    @Test("日程の追加・編集・削除はPack保存までネットワークへ送らない")
    @MainActor
    func periodDraftsStayLocalUntilPackSave() async {
        let edition = edition()
        let original = period(id: "period", edition: edition)
        let edited = Period(
            id: original.id,
            editionId: edition.id,
            title: "夜",
            date: original.date,
            start: original.start,
            end: original.end
        )
        let response = EditionPack(edition: edition, periods: [edited])
        let spy = makeSpy(edition: edition, pack: response)
        let saveSpy = SaveEditionPackUseCaseSpy(response: response)
        let store = TestStore(
            initialState: EditionEditFeature.State(
                festivalID: edition.festivalId,
                pack: EditionPack(edition: edition, periods: [original]),
                activeEditionID: nil
            )
        ) {
            EditionEditFeature()
        } withDependencies: {
            $0[EditionDataFetcherKey.self] = spy
            $0.editionUseCase = EditionUseCase()
            $0[SaveEditionPackUseCaseKey.self] = saveSpy
        }
        store.exhaustivity = .off

        await store.send(.periodTapped(original))
        await store.send(.periodEditor(.presented(.binding(.set(\.period.title, "夜")))))
        await store.send(.periodEditor(.presented(.saveTapped)))
        #expect(store.state.periods == [edited])
        #expect(store.state.isDirty)
        #expect(await spy.calls().isEmpty)

        await store.send(.saveTapped)
        await store.receive(.saveReceived(.success(response)))
        #expect(await saveSpy.packs() == [EditionPack(edition: edition, periods: [edited])])
        #expect(await spy.calls().isEmpty)
        #expect(store.state.periods == [edited])
        #expect(!store.state.isDirty)
        await store.finish()
    }

    @Test("期間削除は下書きから除き、EditionPack保存時に一括反映する")
    @MainActor
    func deletionIsDeferredUntilSave() async {
        let edition = edition()
        let original = period(id: "period", edition: edition)
        let emptyPack = EditionPack(edition: edition, periods: [])
        let spy = makeSpy(edition: edition, pack: emptyPack)
        let saveSpy = SaveEditionPackUseCaseSpy(response: emptyPack)
        let store = TestStore(
            initialState: EditionEditFeature.State(
                festivalID: edition.festivalId,
                pack: EditionPack(edition: edition, periods: [original]),
                activeEditionID: nil
            )
        ) {
            EditionEditFeature()
        } withDependencies: {
            $0[EditionDataFetcherKey.self] = spy
            $0.editionUseCase = EditionUseCase()
            $0[SaveEditionPackUseCaseKey.self] = saveSpy
        }
        store.exhaustivity = .off

        await store.send(.periodTapped(original))
        await store.send(.periodEditor(.presented(.deleteTapped)))
        #expect(store.state.periods.isEmpty)
        #expect(store.state.isDirty)
        #expect(await spy.calls().isEmpty)

        await store.send(.saveTapped)
        await store.receive(.saveReceived(.success(emptyPack)))
        #expect(await saveSpy.packs() == [emptyPack])
        #expect(await spy.calls().isEmpty)
        #expect(store.state.periods.isEmpty)
        await store.finish()
    }

    @Test("Periodが0件でもEdition有効化UseCaseを実行する")
    @MainActor
    func activationIsSeparateAndAllowsEmptyEdition() async {
        let edition = edition()
        let pack = EditionPack(edition: edition, periods: [])
        let active = ActiveEdition(festivalId: edition.festivalId, editionId: edition.id)
        let activationResult = EditionActivationResult(activeEdition: active, appStateReloadError: nil)
        let spy = makeSpy(edition: edition, pack: pack, activeEdition: active)
        let activateSpy = ActivateEditionUseCaseSpy(response: activationResult)
        let store = TestStore(
            initialState: EditionEditFeature.State(
                festivalID: edition.festivalId,
                pack: pack,
                activeEditionID: nil
            )
        ) {
            EditionEditFeature()
        } withDependencies: {
            $0[EditionDataFetcherKey.self] = spy
            $0.editionUseCase = EditionUseCase()
            $0[ActivateEditionUseCaseKey.self] = activateSpy
        }
        store.exhaustivity = .off

        await store.send(.activateTapped)
        await store.receive(.activationReceived(.success(activationResult)))
        #expect(store.state.isActive)
        #expect(store.state.alert == AlertFeature.success("有効な年度に合わせて起動データを更新しました。"))
        #expect(await activateSpy.calls() == [.init(festivalID: "festival", editionID: "edition")])
        #expect(await spy.calls().isEmpty)
        await store.finish()
    }

    @Test("Edition取得失敗はエラーを表示する")
    @MainActor
    func fetchFailureShowsError() async {
        let edition = edition()
        let pack = EditionPack(edition: edition, periods: [])
        let error = AppError.be(.forbidden("権限がありません"))
        let spy = makeSpy(edition: edition, pack: pack, failures: [.fetch: error])
        let store = TestStore(
            initialState: EditionEditFeature.State(
                festivalID: edition.festivalId,
                edition: edition,
                activeEditionID: nil
            )
        ) {
            EditionEditFeature()
        } withDependencies: {
            $0[EditionDataFetcherKey.self] = spy
            $0.editionUseCase = EditionUseCase()
        }
        store.exhaustivity = .off

        await store.send(.onAppear)
        await store.receive(.packReceived(.failure(error)))
        #expect(!store.state.hasLoaded)
        #expect(store.state.hasLoadError)
        #expect(await spy.calls() == [.fetch("festival", 2026)])
        await store.finish()
    }

    @Test("削除確認の取消ではAPIを呼ばず、警告に有効年度と未保存変更を含める")
    @MainActor
    func deletionCancellationDoesNotRequestDeletion() async {
        let edition = edition()
        let original = period(id: "original", edition: edition)
        let changed = period(id: "changed", edition: edition)
        var state = EditionEditFeature.State(
            festivalID: edition.festivalId,
            pack: EditionPack(edition: edition, periods: [original]),
            activeEditionID: edition.id
        )
        state.periods = [original, changed]
        let deleteSpy = DeleteEditionUseCaseSpy(
            response: EditionDeletionResult(wasActive: true, appStateReloadError: nil))
        let store = TestStore(initialState: state) {
            EditionEditFeature()
        } withDependencies: {
            $0[DeleteEditionUseCaseKey.self] = deleteSpy
        }
        store.exhaustivity = .off

        await store.send(.deleteTapped) {
            $0.alert = deleteConfirmationAlert(
                year: edition.year,
                message: "この年度の日程・ルート・地点・通過情報はすべて削除され、元に戻せません。\n現在の有効年度も解除されます。\n未保存の編集内容も破棄されます。"
            )
        }
        await store.send(.alert(.presented(.cancelTapped))) { $0.alert = nil }

        #expect(await deleteSpy.calls().isEmpty)
        await store.finish()
    }

    @Test("削除確認後は削除中を表示し、操作完了で編集画面を復帰可能にする")
    @MainActor
    func deletionConfirmationStartsAndCompletesRequest() async {
        let edition = edition()
        let result = EditionDeletionResult(wasActive: true, appStateReloadError: nil)
        let deleteSpy = DeleteEditionUseCaseSpy(response: result)
        let store = TestStore(
            initialState: EditionEditFeature.State(
                festivalID: edition.festivalId,
                pack: EditionPack(edition: edition, periods: []),
                activeEditionID: edition.id
            )
        ) {
            EditionEditFeature()
        } withDependencies: {
            $0[DeleteEditionUseCaseKey.self] = deleteSpy
        }
        store.exhaustivity = .off

        await store.send(.deleteTapped)
        await store.send(.alert(.presented(.confirmTapped))) { $0.alert = nil }
        await store.receive(.deleteConfirmed) { $0.isDeleting = true }
        await store.receive(.deleteReceived(.success(result))) { $0.isDeleting = false }

        #expect(await deleteSpy.calls() == [.init(festivalID: edition.festivalId, year: edition.year, wasActive: true)])
        await store.finish()
    }

    @Test("削除中は編集画面を閉じない")
    @MainActor
    func deletionInProgressCannotDismissEditor() async {
        let edition = edition()
        var state = EditionEditFeature.State(
            festivalID: edition.festivalId,
            pack: EditionPack(edition: edition, periods: []),
            activeEditionID: nil
        )
        state.isDeleting = true
        let store = TestStore(initialState: state) {
            EditionEditFeature()
        }

        await store.send(.closeTapped)
        #expect(store.state.isDeleting)
        await store.finish()
    }

    @Test("削除API失敗後は画面を保ち、再試行の確認を開ける")
    @MainActor
    func deletionFailureKeepsEditorAndAllowsRetry() async {
        let edition = edition()
        let error = AppError.be(.network("offline"))
        let deleteSpy = DeleteEditionUseCaseSpy(
            response: EditionDeletionResult(wasActive: false, appStateReloadError: nil),
            failure: error
        )
        let store = TestStore(
            initialState: EditionEditFeature.State(
                festivalID: edition.festivalId,
                pack: EditionPack(edition: edition, periods: []),
                activeEditionID: nil
            )
        ) {
            EditionEditFeature()
        } withDependencies: {
            $0[DeleteEditionUseCaseKey.self] = deleteSpy
        }
        store.exhaustivity = .off

        await store.send(.deleteTapped)
        await store.send(.alert(.presented(.confirmTapped))) { $0.alert = nil }
        await store.receive(.deleteConfirmed) { $0.isDeleting = true }
        await store.receive(.deleteReceived(.failure(error))) {
            $0.isDeleting = false
            $0.alert = AlertFeature.error("年度の削除に失敗しました。画面はそのままです。\n\(error.message)")
        }
        await store.send(.alert(.presented(.okTapped))) { $0.alert = nil }
        await store.send(.deleteTapped) {
            $0.alert = deleteConfirmationAlert(
                year: edition.year,
                message: "この年度の日程・ルート・地点・通過情報はすべて削除され、元に戻せません。"
            )
        }

        #expect(store.state.edition == edition)
        #expect(!store.state.isDeleting)
        #expect(
            await deleteSpy.calls() == [.init(festivalID: edition.festivalId, year: edition.year, wasActive: false)])
        await store.finish()
    }

    @Test("保存失敗を表示しつつサーバーのPackを再取得し編集内容は保つ")
    @MainActor
    func saveFailureRefreshesServerSnapshot() async {
        let edition = edition()
        let period = period(id: "period", edition: edition)
        let pack = EditionPack(edition: edition, periods: [period])
        let error = AppError.be(.forbidden("権限がありません"))
        let spy = makeSpy(edition: edition, pack: pack)
        let store = TestStore(
            initialState: EditionEditFeature.State(
                festivalID: edition.festivalId,
                pack: pack,
                activeEditionID: nil
            )
        ) {
            EditionEditFeature()
        } withDependencies: {
            $0[EditionDataFetcherKey.self] = spy
            $0.editionUseCase = EditionUseCase()
        }
        store.exhaustivity = .off

        await store.send(.saveReceived(.failure(error)))
        await store.receive(.serverSnapshotReceived(.success(pack)))
        #expect(store.state.alert == AlertFeature.error("保存に失敗しました。編集内容は保持しています。\n権限がありません"))
        #expect(store.state.periods == [period])
        #expect(await spy.calls() == [.fetch("festival", 2026)])
        await store.finish()
    }

    private func makeSpy(
        edition: Edition,
        pack: EditionPack,
        activeEdition: ActiveEdition? = nil,
        failures: [EditionDataFetcherSpy.Operation: AppError] = [:]
    ) -> EditionDataFetcherSpy {
        EditionDataFetcherSpy(
            list: EditionListResponse(editions: [edition], activeEditionId: nil),
            pack: pack,
            activeEdition: activeEdition ?? ActiveEdition(festivalId: edition.festivalId, editionId: edition.id),
            failures: failures
        )
    }

    private func edition() -> Edition {
        Edition(id: "edition", festivalId: "festival", year: 2026)
    }

    private func period(id: Period.ID, edition: Edition) -> Period {
        Period(
            id: id,
            editionId: edition.id,
            title: "昼",
            date: SimpleDate(year: edition.year, month: 10, day: 1),
            start: SimpleTime(hour: 9, minute: 0),
            end: SimpleTime(hour: 12, minute: 0)
        )
    }

    private func deleteConfirmationAlert(year: Int, message: String) -> AlertFeature.State {
        AlertFeature.State {
            TextState("\(String(year))年度を削除しますか？")
        } actions: {
            ButtonState(role: .cancel, action: .cancelTapped) {
                TextState("キャンセル")
            }
            ButtonState(role: .destructive, action: .confirmTapped) {
                TextState("削除")
            }
        } message: {
            TextState(message)
        }
    }
}
