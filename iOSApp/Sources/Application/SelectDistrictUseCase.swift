import ComposableArchitecture
import Dependencies
import Foundation
import Shared

enum DistrictSelectionResult: Equatable, Sendable {
    case selected(Route.ID?)
    case unavailable
    case notAllowed
    case stale
}

protocol SelectDistrictUseCaseProtocol: Sendable {
    func callAsFunction(districtId: District.ID?, appState: Shared<AppState?>?) async throws -> DistrictSelectionResult
}

struct SelectDistrictUseCase: SelectDistrictUseCaseProtocol {
    @Dependency(SceneDataFetcherKey.self) private var dataFetcher
    @Dependency(SceneSessionCoordinatorKey.self) private var sessionCoordinator
    @Dependency(UserDefaltsManagerKey.self) private var userDefaults
    @Dependency(\.authProvider) private var authProvider
    @Dependency(\.locationUsecase) private var locationUsecase

    func callAsFunction(districtId: District.ID?, appState: Shared<AppState?>?) async throws -> DistrictSelectionResult
    {
        guard let districtId else {
            userDefaults.saveDefaultDistrictId(nil)
            if let appState {
                clearDistrictState(in: appState)
            }
            return .selected(nil)
        }

        let context = appState.map { beginDistrictStateLoad(in: $0) }
        let trackingDistrictId =
            appState?.wrappedValue?.districtState?.districtId
            ?? userDefaults.defaultDistrictId
        let resolution = await resolveLaunchPacks(
            districtID: districtId,
            using: dataFetcher,
            shouldLoadDistrict: { pack in
                pack.isLoginAllowed && pack.districts.contains { $0.id == districtId }
            }
        )

        switch resolution {
        case .available(let festivalPack, let districtPack):
            if let appState, let context, appState.wrappedValue != nil {
                let application = applyConsistentLaunchResponses(
                    festivalPack: festivalPack,
                    districtPack: districtPack,
                    districtId: districtId,
                    context: context,
                    to: appState
                )
                guard application == .applied else { return .stale }
            }
            userDefaults.saveDefaultFestivalId(festivalPack.festival.id)
            userDefaults.saveDefaultDistrictId(districtId)
            return .selected(districtPack.currentRouteId)
        case .festivalOnly(let festivalPack):
            if !festivalPack.isLoginAllowed {
                let requestId: UUID
                if let context {
                    guard let sessionId = context.sessionId else { return .stale }
                    guard let nextSessionId = await sessionCoordinator.beginSession(ifCurrent: sessionId) else {
                        return .stale
                    }
                    requestId = nextSessionId
                    if let appState {
                        let application = applyConsistentLaunchResponses(
                            festivalPack: festivalPack,
                            districtPack: nil,
                            districtId: districtId,
                            context: context,
                            to: appState
                        )
                        guard application == .loginNotAllowed else { return .stale }
                    }
                } else {
                    requestId = await sessionCoordinator.beginSession()
                }

                try? await authProvider.signOut()
                guard await sessionCoordinator.isCurrent(requestId) else { return .stale }
                if let trackingDistrictId {
                    await locationUsecase.stop(id: trackingDistrictId)
                }
                guard await sessionCoordinator.isCurrent(requestId) else { return .stale }
                if let appState, let context {
                    let installed = appState.withLock { value -> Bool in
                        guard let existing = value,
                            existing.sessionId == context.sessionId,
                            existing.districtLoadRequestId == context.requestId
                        else { return false }
                        value = AppState(festivalPack: festivalPack, sessionId: requestId)
                        return true
                    }
                    guard installed else { return .stale }
                }
                userDefaults.saveDefaultFestivalId(festivalPack.festival.id)
                userDefaults.saveDefaultDistrictId(nil)
                return .notAllowed
            }
            if let appState, let context, appState.wrappedValue != nil {
                let application = applyConsistentLaunchResponses(
                    festivalPack: festivalPack,
                    districtPack: nil,
                    districtId: districtId,
                    context: context,
                    to: appState
                )
                guard application == .districtUnavailable else { return .stale }
            }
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

enum SelectDistrictUseCaseKey: DependencyKey {
    static let liveValue: any SelectDistrictUseCaseProtocol = SelectDistrictUseCase()
}
