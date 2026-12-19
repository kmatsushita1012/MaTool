import ComposableArchitecture
import Shared
@testable import iOSApp

actor EditionDataFetcherSpy: EditionDataFetcherProtocol {
    enum Operation: Hashable, Sendable {
        case fetchList
        case create
        case fetch
        case update
        case activate
        case delete
    }

    enum Call: Equatable, Sendable {
        case fetchList(Festival.ID)
        case create(Festival.ID, Int)
        case fetch(Festival.ID, Int)
        case update(Int, [Period.ID])
        case activate(Festival.ID, Edition.ID)
        case delete(Festival.ID, Int)
    }

    private(set) var list: EditionListResponse
    let pack: EditionPack
    let createdPack: EditionPack
    let activeEdition: ActiveEdition
    let failures: [Operation: AppError]
    let updatedPack: EditionPack?
    private var recorded: [Call] = []

    init(
        list: EditionListResponse,
        pack: EditionPack,
        activeEdition: ActiveEdition,
        failures: [Operation: AppError] = [:],
        createdPack: EditionPack? = nil,
        updatedPack: EditionPack? = nil
    ) {
        self.list = list
        self.pack = pack
        self.createdPack = createdPack ?? pack
        self.activeEdition = activeEdition
        self.failures = failures
        self.updatedPack = updatedPack
    }

    func calls() -> [Call] { recorded }

    func fetchList(festivalID: Festival.ID) async throws -> EditionListResponse {
        recorded.append(.fetchList(festivalID))
        try checkFailure(.fetchList)
        return list
    }

    func create(festivalID: Festival.ID, year: Int) async throws -> EditionPack {
        recorded.append(.create(festivalID, year))
        try checkFailure(.create)
        return createdPack
    }

    func fetch(festivalID: Festival.ID, year: Int) async throws -> EditionPack {
        recorded.append(.fetch(festivalID, year))
        try checkFailure(.fetch)
        return pack
    }

    func update(_ pack: EditionPack) async throws -> EditionPack {
        recorded.append(.update(pack.edition.year, pack.periods.map(\.id)))
        try checkFailure(.update)
        return updatedPack ?? pack
    }

    func activate(festivalID: Festival.ID, editionID: Edition.ID) async throws -> ActiveEdition {
        recorded.append(.activate(festivalID, editionID))
        try checkFailure(.activate)
        list = EditionListResponse(editions: list.editions, activeEditionId: editionID)
        return ActiveEdition(festivalId: festivalID, editionId: editionID)
    }

    func delete(festivalID: Festival.ID, year: Int) async throws {
        recorded.append(.delete(festivalID, year))
        try checkFailure(.delete)
        let deletedEditionID = list.editions.first(where: { $0.year == year })?.id
        list = EditionListResponse(
            editions: list.editions.filter { $0.year != year },
            activeEditionId: list.activeEditionId == deletedEditionID ? nil : list.activeEditionId
        )
    }

    private func checkFailure(_ operation: Operation) throws {
        if let error = failures[operation] { throw error }
    }
}

actor ActivateEditionUseCaseSpy: ActivateEditionUseCaseProtocol {
    struct Call: Equatable, Sendable {
        let festivalID: Festival.ID
        let editionID: Edition.ID
    }

    private let response: EditionActivationResult
    private let failure: AppError?
    private var recordedCalls: [Call] = []

    init(response: EditionActivationResult, failure: AppError? = nil) {
        self.response = response
        self.failure = failure
    }

    func calls() -> [Call] { recordedCalls }

    func callAsFunction(
        festivalID: Festival.ID,
        editionID: Edition.ID,
        appState: Shared<AppState?>
    ) async throws -> EditionActivationResult {
        recordedCalls.append(Call(festivalID: festivalID, editionID: editionID))
        if let failure { throw failure }
        return response
    }
}

actor DeleteEditionUseCaseSpy: DeleteEditionUseCaseProtocol {
    struct Call: Equatable, Sendable {
        let festivalID: Festival.ID
        let year: Int
        let wasActive: Bool
    }

    private let response: EditionDeletionResult
    private let failure: AppError?
    private var recordedCalls: [Call] = []

    init(response: EditionDeletionResult, failure: AppError? = nil) {
        self.response = response
        self.failure = failure
    }

    func calls() -> [Call] { recordedCalls }

    func callAsFunction(
        festivalID: Festival.ID,
        year: Int,
        wasActive: Bool,
        appState: Shared<AppState?>
    ) async throws -> EditionDeletionResult {
        _ = appState
        recordedCalls.append(Call(festivalID: festivalID, year: year, wasActive: wasActive))
        if let failure { throw failure }
        return response
    }
}

actor SaveEditionPackUseCaseSpy: SaveEditionPackUseCaseProtocol {
    private let response: EditionPack
    private let failure: AppError?
    private var recordedPacks: [EditionPack] = []

    init(response: EditionPack, failure: AppError? = nil) {
        self.response = response
        self.failure = failure
    }

    func packs() -> [EditionPack] { recordedPacks }

    func callAsFunction(_ pack: EditionPack, appState: Shared<AppState?>) async throws -> EditionPack {
        recordedPacks.append(pack)
        if let failure { throw failure }
        return response
    }
}
