import ComposableArchitecture
import Dependencies
import Foundation
import Shared

enum DistrictStateLoadResult: Equatable, Sendable {
    case loaded(LaunchDistrictPack)
    case unavailable
    case notAllowed
    case stale
}

protocol LoadDistrictStateUseCaseProtocol: Sendable {
    func callAsFunction(
        districtId: District.ID,
        periodId: Period.ID?,
        appState: Shared<AppState?>
    ) async throws -> DistrictStateLoadResult
}

extension LoadDistrictStateUseCaseProtocol {
    func callAsFunction(districtId: District.ID, appState: Shared<AppState?>) async throws -> DistrictStateLoadResult {
        try await callAsFunction(districtId: districtId, periodId: nil, appState: appState)
    }
}

struct LoadDistrictStateUseCase: LoadDistrictStateUseCaseProtocol {
    @Dependency(SceneDataFetcherKey.self) private var dataFetcher
    @Dependency(SceneSessionCoordinatorKey.self) private var sessionCoordinator
    @Dependency(UserDefaltsManagerKey.self) private var userDefaults
    @Dependency(\.authProvider) private var authProvider
    @Dependency(\.locationUsecase) private var locationUsecase

    func callAsFunction(
        districtId: District.ID,
        periodId: Period.ID? = nil,
        appState: Shared<AppState?>
    ) async throws -> DistrictStateLoadResult {
        let trackingDistrictId =
            appState.wrappedValue?.districtState?.districtId
            ?? userDefaults.defaultDistrictId
        let context = beginDistrictStateLoad(in: appState)

        let resolution = await resolveLaunchPacks(
            districtID: districtId,
            periodID: periodId,
            using: dataFetcher,
            shouldLoadDistrict: { pack in
                pack.isLoginAllowed && pack.districts.contains { $0.id == districtId }
            }
        )

        switch resolution {
        case .available(let festivalPack, let districtPack):
            let application = applyConsistentLaunchResponses(
                festivalPack: festivalPack,
                districtPack: districtPack,
                districtId: districtId,
                context: context,
                to: appState
            )
            if appState.wrappedValue == nil {
                return .loaded(districtPack)
            }
            return application == .applied ? .loaded(districtPack) : .stale
        case .festivalOnly(let festivalPack):
            if !festivalPack.isLoginAllowed {
                guard let sessionId = context.sessionId,
                    let requestId = await sessionCoordinator.beginSession(ifCurrent: sessionId)
                else {
                    return .stale
                }
                let application = applyConsistentLaunchResponses(
                    festivalPack: festivalPack,
                    districtPack: nil,
                    districtId: districtId,
                    context: context,
                    to: appState
                )
                guard application == .loginNotAllowed else { return .stale }

                try? await authProvider.signOut()
                guard await sessionCoordinator.isCurrent(requestId) else { return .stale }
                if let trackingDistrictId {
                    await locationUsecase.stop(id: trackingDistrictId)
                }
                guard await sessionCoordinator.isCurrent(requestId) else { return .stale }
                let installed = appState.withLock { value -> Bool in
                    guard let existing = value,
                        existing.sessionId == context.sessionId,
                        existing.districtLoadRequestId == context.requestId
                    else { return false }
                    value = AppState(festivalPack: festivalPack, sessionId: requestId)
                    return true
                }
                guard installed else { return .stale }
                userDefaults.saveDefaultFestivalId(festivalPack.festival.id)
                userDefaults.saveDefaultDistrictId(nil)
                return .notAllowed
            }
            let application = applyConsistentLaunchResponses(
                festivalPack: festivalPack,
                districtPack: nil,
                districtId: districtId,
                context: context,
                to: appState
            )
            guard application == .districtUnavailable else { return .stale }
            userDefaults.saveDefaultFestivalId(festivalPack.festival.id)
            userDefaults.saveDefaultDistrictId(nil)
            return .unavailable
        case .festivalFailed(let error), .editionMismatch(let error):
            throw error
        case .districtFailed(_, let error):
            throw error
        }
    }
}

enum LoadDistrictStateUseCaseKey: DependencyKey {
    static let liveValue: any LoadDistrictStateUseCaseProtocol = LoadDistrictStateUseCase()
}
