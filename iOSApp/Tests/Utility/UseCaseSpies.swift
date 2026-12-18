import ComposableArchitecture
import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

actor FetchDistrictUseCaseSpy: FetchDistrictUseCaseProtocol {
    let pack: DistrictPack?
    let districts: [District]?
    private(set) var requestedIDs: [District.ID] = []
    private(set) var requestedFestivalIDs: [Festival.ID] = []

    init(pack: DistrictPack? = nil, districts: [District]? = nil) {
        self.pack = pack
        self.districts = districts
    }

    func callAsFunction(districtId: District.ID) async throws -> DistrictPack {
        requestedIDs.append(districtId)
        guard let pack else {
            Issue.record("Unexpected FetchDistrictUseCaseSpy call: \(districtId)")
            throw SpyInvocationError.unexpected("FetchDistrictUseCase \(districtId)")
        }
        return pack
    }

    func fetchAll(festivalId: Festival.ID) async throws -> [District] {
        requestedFestivalIDs.append(festivalId)
        guard let districts else {
            Issue.record("Unexpected FetchDistrictUseCaseSpy fetchAll call: \(festivalId)")
            throw SpyInvocationError.unexpected("FetchDistrictUseCase.fetchAll \(festivalId)")
        }
        return districts
    }
}

final class GetSceneSelectionUseCaseSpy: GetSceneSelectionUseCaseProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var selection: SceneSelection
    private var count = 0

    init(selection: SceneSelection) { self.selection = selection }

    var callCount: Int { lock.withLock { count } }

    func callAsFunction() -> SceneSelection {
        lock.withLock { count += 1 }
        return selection
    }
}

actor FailingFestivalListUseCaseSpy: FetchFestivalListUseCaseProtocol {
    private var fetchCalls = 0

    func callAsFunction() async throws -> [Festival] {
        fetchCalls += 1
        throw AppError.be(.network("network"))
    }

    func fetchCallCount() -> Int { fetchCalls }
}

actor FetchRoutePackUseCaseSpy: FetchRoutePackUseCaseProtocol {
    let pack: RoutePack
    private(set) var requestedIDs: [Route.ID] = []

    init(pack: RoutePack) { self.pack = pack }

    func callAsFunction(routeId: Route.ID) async throws -> RoutePack {
        requestedIDs.append(routeId)
        return pack
    }
}

actor RouteLoadUseCaseSpy: LoadRouteStateUseCaseProtocol {
    private let responses: [Route.ID: RoutePack]
    private let isDeferred: Bool
    private(set) var routeIDs: [Route.ID] = []
    private var latestRequestId = 0
    private var requestCounts: [Route.ID: Int] = [:]
    private var pending: [Route.ID: [Int: CheckedContinuation<RoutePack?, Error>]] = [:]
    private var requestWaiters: [Route.ID: [Int: [CheckedContinuation<Void, Never>]]] = [:]

    init(responses: [Route.ID: RoutePack] = [:], isDeferred: Bool = false) {
        self.responses = responses
        self.isDeferred = isDeferred
    }

    func callAsFunction(routeId: Route.ID, appState: Shared<AppState?>) async throws -> RoutePack? {
        routeIDs.append(routeId)
        let requestId = routeIDs.count
        latestRequestId = requestId
        let occurrence = requestCounts[routeId, default: 0] + 1
        requestCounts[routeId] = occurrence

        let response: RoutePack?
        if isDeferred {
            response = try await withCheckedThrowingContinuation { continuation in
                pending[routeId, default: [:]][occurrence] = continuation
                requestWaiters[routeId]?.removeValue(forKey: occurrence)?.forEach { $0.resume() }
            }
        } else {
            requestWaiters[routeId]?.removeValue(forKey: occurrence)?.forEach { $0.resume() }
            response = responses[routeId]
        }

        guard latestRequestId == requestId, let response else { return nil }
        appState.withLock { current in
            guard var updated = current else { return }
            updated.districtState?.upsertRoute(response.route)
            updated.routeState = RouteState(response)
            current = updated
        }
        return response
    }

    func waitForRequest(_ routeId: Route.ID, occurrence: Int = 1) async {
        guard requestCounts[routeId, default: 0] < occurrence else { return }
        await withCheckedContinuation { continuation in
            requestWaiters[routeId, default: [:]][occurrence, default: []].append(continuation)
        }
    }

    func complete(_ routeId: Route.ID, occurrence: Int = 1, with response: RoutePack?) {
        pending[routeId]?.removeValue(forKey: occurrence)?.resume(returning: response)
    }

    func fail(_ routeId: Route.ID, occurrence: Int = 1, with error: AppError) {
        pending[routeId]?.removeValue(forKey: occurrence)?.resume(throwing: error)
    }
}

actor PublicMapAdUsecaseSpy: PublicMapAdUsecaseProtocol {
    struct Selection: Sendable {
        let userRole: UserRole
        let districtId: District.ID
        let hasDisplayableContent: Bool
        let isAdSuppressed: @Sendable () -> Bool
    }

    private(set) var sessionPreparations = 0
    private(set) var preparationSuppressionValues: [Bool] = []
    private(set) var selections: [Selection] = []

    func prepareSession(isAdSuppressed: @escaping @Sendable () -> Bool) async {
        sessionPreparations += 1
        preparationSuppressionValues.append(isAdSuppressed())
    }
    func handleDistrictSelectionResult(
        userRole: UserRole,
        districtId: District.ID,
        hasDisplayableContent: Bool,
        isAdSuppressed: @escaping @Sendable () -> Bool
    ) async {
        selections.append(
            .init(
                userRole: userRole,
                districtId: districtId,
                hasDisplayableContent: hasDisplayableContent,
                isAdSuppressed: isAdSuppressed
            ))
    }

    func isAdSuppressed(forSelectionAt index: Int = 0) -> Bool? {
        guard selections.indices.contains(index) else { return nil }
        return selections[index].isAdSuppressed()
    }
}

actor StoreAdBannerUsecaseSpy: StoreAdBannerUsecaseProtocol {
    private let candidate: AdCandidate?
    private(set) var requestedFestivalIDs: [Festival.ID] = []
    private(set) var reportedImpressions: [AdCandidate] = []

    init(candidate: AdCandidate? = nil) {
        self.candidate = candidate
    }

    func nextBanner(festivalId: Festival.ID) async throws -> AdCandidate? {
        requestedFestivalIDs.append(festivalId)
        return candidate
    }

    func reportImpression(_ candidate: AdCandidate) async {
        reportedImpressions.append(candidate)
    }
}

actor DistrictLoadSpy: LoadDistrictStateUseCaseProtocol {
    private let response: LaunchDistrictPack
    private var periodId: Period.ID?
    private var districtIDs: [District.ID] = []

    init(response: LaunchDistrictPack) { self.response = response }

    func callAsFunction(
        districtId: District.ID,
        periodId: Period.ID?,
        appState: Shared<AppState?>
    ) async throws -> DistrictStateLoadResult {
        self.periodId = periodId
        districtIDs.append(districtId)
        return .loaded(response)
    }

    func receivedPeriodId() -> Period.ID? { periodId }
    func receivedDistrictIDs() -> [District.ID] { districtIDs }
}

struct SupersedingRouteDataFetcherSpy: RouteDataFetcherProtocol {
    let appState: Shared<AppState?>
    let response: RoutePack

    func fetchHistory(districtID: District.ID, before editionID: Edition.ID) async throws -> [EditionRouteGroup] {
        throw CancellationError()
    }

    func fetchAll(districtID: District.ID, query: Query) async throws -> [Route] {
        throw CancellationError()
    }

    func fetch(routeID: Route.ID) async throws -> RoutePack {
        appState.withLock { current in
            guard var updated = current else { return }
            updated.routeLoadRequestId = UUID()
            current = updated
        }
        return response
    }

    func update(_ route: Route, points: [Point], passages: [RoutePassage]) async throws -> RoutePack {
        throw CancellationError()
    }

    func create(districtID: District.ID, route: Route, points: [Point], passages: [RoutePassage]) async throws
        -> RoutePack
    {
        throw CancellationError()
    }

    func delete(_ routeID: Route.ID) async throws {
        throw CancellationError()
    }
}

// Default use-case spies record unexpected work without reaching live services.
actor LaunchSceneUseCaseSpy: LaunchSceneUseCaseProtocol {
    private let response: (LaunchState, StatusCheckResult?)?
    private(set) var calls = 0

    init(response: (LaunchState, StatusCheckResult?)? = nil) {
        self.response = response
    }

    func callAsFunction(appState: Shared<AppState?>?) async -> (LaunchState, StatusCheckResult?) {
        calls += 1
        guard let response else {
            Issue.record("Unexpected LaunchSceneUseCaseSpy call")
            return (.loading, nil)
        }
        return response
    }
}

actor SignOutUseCaseSpy: SignOutUseCaseProtocol {
    private let result: Result<LaunchState, AppError>?
    private let forcedResult: ForcedSignOutResult
    private(set) var calls = 0
    private(set) var forcedSignOutRequests: [(UUID, String)] = []

    init(
        result: Result<LaunchState, AppError>? = nil,
        forcedResult: ForcedSignOutResult = .ignored
    ) {
        self.result = result
        self.forcedResult = forcedResult
    }

    func callAsFunction(appState: Shared<AppState?>) async throws -> LaunchState {
        calls += 1
        if let result { return try result.get() }
        Issue.record("Unexpected SignOutUseCaseSpy call")
        throw SpyInvocationError.unexpected("SignOutUseCase")
    }

    func forceSignOut(
        appState: Shared<AppState?>,
        expectedSessionId: UUID,
        accessTokenFingerprint: String
    ) async -> ForcedSignOutResult {
        forcedSignOutRequests.append((expectedSessionId, accessTokenFingerprint))
        return forcedResult
    }
}

actor AutoCreateEditionUseCaseSpy: AutoCreateEditionUseCaseProtocol {
    struct Call: Equatable, Sendable {
        let sourceEdition: Edition
        let targetYear: Int
    }

    private let result: Result<EditionPack, AppError>
    private(set) var recorded: [Call] = []

    init(result: Result<EditionPack, AppError>) {
        self.result = result
    }

    func calls() -> [Call] { recorded }

    func callAsFunction(sourceEdition: Edition, targetYear: Int) async throws -> EditionPack {
        recorded.append(Call(sourceEdition: sourceEdition, targetYear: targetYear))
        return try result.get()
    }
}

actor UnconfiguredLoadDistrictStateUseCaseSpy: LoadDistrictStateUseCaseProtocol {
    private(set) var requestedDistrictIDs: [District.ID] = []

    func callAsFunction(
        districtId: District.ID,
        periodId: Period.ID?,
        appState: Shared<AppState?>
    ) async throws -> DistrictStateLoadResult {
        requestedDistrictIDs.append(districtId)
        Issue.record("Unexpected LoadDistrictStateUseCaseSpy call: \(districtId)")
        throw SpyInvocationError.unexpected("LoadDistrictStateUseCase \(districtId)")
    }
}

actor ConfirmSignInUseCaseSpy: ConfirmSignInUseCaseProtocol {
    private(set) var passwords: [String] = []
    private let result: Result<ConfirmSignInState, AppError>

    init(result: Result<ConfirmSignInState, AppError>) {
        self.result = result
    }

    func callAsFunction(password: String, appState: Shared<AppState?>?) async throws -> ConfirmSignInState {
        passwords.append(password)
        return try result.get()
    }
}

actor CreateDistrictUseCaseSpy: CreateDistrictUseCaseProtocol {
    struct Call: Equatable, Sendable {
        let name: String
        let email: String
        let festivalId: Festival.ID
    }
    private(set) var calls: [Call] = []
    let result: Result<DistrictPack, AppError>

    init(result: Result<DistrictPack, AppError>) { self.result = result }

    func callAsFunction(
        name: String, email: String, festivalId: Festival.ID,
        appState: Shared<AppState?>
    ) async throws -> DistrictPack {
        calls.append(Call(name: name, email: email, festivalId: festivalId))
        return try result.get()
    }
}

actor ReissueDistrictUseCaseSpy: ReissueDistrictUseCaseProtocol {
    struct Call: Equatable, Sendable {
        let districtId: District.ID
        let email: String
    }
    private(set) var calls: [Call] = []
    let result: Result<DistrictPack, AppError>

    init(result: Result<DistrictPack, AppError>) { self.result = result }

    func callAsFunction(
        districtId: District.ID, email: String,
        appState: Shared<AppState?>
    ) async throws -> DistrictPack {
        calls.append(Call(districtId: districtId, email: email))
        return try result.get()
    }
}

actor SelectFestivalUseCaseSpy: SelectFestivalUseCaseProtocol {
    private(set) var festivalIDs: [Festival.ID] = []
    private let error: AppError

    init(error: AppError) { self.error = error }

    func callAsFunction(
        festivalId: Festival.ID, appState: Shared<AppState?>?,
        signOutCurrentUser: Bool
    ) async throws -> FestivalSelectionResult {
        festivalIDs.append(festivalId)
        throw error
    }
}

actor SelectDistrictUseCaseSpy: SelectDistrictUseCaseProtocol {
    private(set) var districtIDs: [District.ID?] = []
    private let error: AppError

    init(error: AppError) { self.error = error }

    func callAsFunction(
        districtId: District.ID?, appState: Shared<AppState?>?
    ) async throws -> DistrictSelectionResult {
        districtIDs.append(districtId)
        throw error
    }
}

actor SignInUseCaseSpy: SignInUseCaseProtocol {
    struct Call: Equatable, Sendable {
        let username: String
        let password: String
    }
    private(set) var calls: [Call] = []
    private let result: Result<SignInState, AppError>

    init(result: Result<SignInState, AppError>) { self.result = result }

    func callAsFunction(
        username: String, password: String, appState: Shared<AppState?>?
    ) async throws -> SignInState {
        calls.append(Call(username: username, password: password))
        return try result.get()
    }
}

actor ResetPasswordUseCaseSpy: ResetPasswordUseCaseProtocol {
    private(set) var usernames: [String] = []
    private let result: Result<Void, AppError>

    init(result: Result<Void, AppError> = .success(())) { self.result = result }

    func callAsFunction(username: String) async throws {
        usernames.append(username)
        try result.get()
    }
}

actor ConfirmResetPasswordUseCaseSpy: ConfirmResetPasswordUseCaseProtocol {
    struct Call: Equatable, Sendable {
        let username: String
        let newPassword: String
        let code: String
    }
    private(set) var calls: [Call] = []
    private let result: Result<Void, AppError>

    init(result: Result<Void, AppError> = .success(())) { self.result = result }

    func callAsFunction(username: String, newPassword: String, code: String) async throws {
        calls.append(Call(username: username, newPassword: newPassword, code: code))
        try result.get()
    }
}

actor UpdateEmailUseCaseSpy: UpdateEmailUseCaseProtocol {
    private(set) var emails: [String] = []
    private let result: Result<UpdateEmailState, AppError>

    init(result: Result<UpdateEmailState, AppError>) { self.result = result }

    func callAsFunction(email: String) async throws -> UpdateEmailState {
        emails.append(email)
        return try result.get()
    }
}

actor ConfirmUpdateEmailUseCaseSpy: ConfirmUpdateEmailUseCaseProtocol {
    private(set) var codes: [String] = []
    private let result: Result<Void, AppError>

    init(result: Result<Void, AppError> = .success(())) { self.result = result }

    func callAsFunction(code: String) async throws {
        codes.append(code)
        try result.get()
    }
}

actor FetchLocationUseCaseSpy: FetchLocationUseCaseProtocol {
    private(set) var festivalIDs: [Festival.ID] = []
    private(set) var refreshedFestivalIDs: [Festival.ID] = []
    private let result: Result<[FloatLocation], AppError>

    init(result: Result<[FloatLocation], AppError>) { self.result = result }

    func callAsFunction(
        festivalId: Festival.ID, appState: Shared<AppState?>
    ) async throws -> [FloatLocation] {
        festivalIDs.append(festivalId)
        return try result.get()
    }

    func refresh(festivalId: Festival.ID, appState: Shared<AppState?>) async throws -> [FloatLocation] {
        refreshedFestivalIDs.append(festivalId)
        return try result.get()
    }
}
