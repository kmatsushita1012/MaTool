import ComposableArchitecture
import Dependencies
import Foundation
import Shared

enum LaunchPacksResolution: Sendable {
    case available(festival: LaunchFestivalPack, district: LaunchDistrictPack)
    case festivalOnly(LaunchFestivalPack)
    case festivalFailed(AppError)
    case districtFailed(festival: LaunchFestivalPack, error: AppError)
    case editionMismatch(AppError)
}

protocol LaunchSceneUseCaseProtocol: Sendable {
    func callAsFunction(appState: Shared<AppState?>?) async -> (LaunchState, StatusCheckResult?)
}

struct LaunchSceneUseCase: LaunchSceneUseCaseProtocol {
    @Dependency(SceneDataFetcherKey.self) private var dataFetcher
    @Dependency(SceneSessionCoordinatorKey.self) private var sessionCoordinator
    @Dependency(\.authProvider) private var authProvider
    @Dependency(AppStatusClientKey.self) private var appStatusClient
    @Dependency(UserDefaltsManagerKey.self) private var userDefaults

    func callAsFunction(appState: Shared<AppState?>?) async -> (LaunchState, StatusCheckResult?) {
        var requestId = await sessionCoordinator.beginSession()
        appState?.withLock { $0 = nil }
        async let appStatusTask = appStatusClient.checkStatus()
        var userRole: UserRole = .guest
        var festivalId: Festival.ID?
        do {
            try authProvider.initialize()
            do {
                userRole = try await authProvider.getUserRole()
            } catch {
                guard let nextRequestId = await signOutIfCurrent(requestId) else {
                    return (.loading, await appStatusTask)
                }
                requestId = nextRequestId
                userRole = .guest
            }
            guard let selectedFestivalId = userDefaults.defaultFestivalId else {
                return (.onboarding, await appStatusTask)
            }
            festivalId = selectedFestivalId
            if let districtId = userDefaults.defaultDistrictId {
                let resolution = await resolveLaunchPacks(
                    districtID: districtId,
                    using: dataFetcher,
                    shouldLoadDistrict: { pack in
                        pack.isLoginAllowed && pack.districts.contains { $0.id == districtId }
                    }
                )
                guard await sessionCoordinator.isCurrent(requestId) else {
                    return (.loading, await appStatusTask)
                }

                switch resolution {
                case .available(let festivalResponse, let districtResponse):
                    if let appState {
                        appState.withLock {
                            $0 = AppState(
                                festivalPack: festivalResponse,
                                districtPack: districtResponse,
                                districtId: districtId,
                                sessionId: requestId
                            )
                        }
                    }
                    return (.district(userRole, districtResponse.currentRouteId), await appStatusTask)
                case .festivalOnly(let festivalResponse):
                    if !festivalResponse.isLoginAllowed {
                        guard let nextRequestId = await signOutIfCurrent(requestId) else {
                            return (.loading, await appStatusTask)
                        }
                        requestId = nextRequestId
                        userRole = .guest
                    }
                    userDefaults.saveDefaultFestivalId(festivalResponse.festival.id)
                    userDefaults.saveDefaultDistrictId(nil)
                    if let appState {
                        appState.withLock { $0 = AppState(festivalPack: festivalResponse, sessionId: requestId) }
                    }
                    return (.festival(userRole), await appStatusTask)
                case .districtFailed(let festivalResponse, let error):
                    guard isBackendUnauthorized(error), userRole != .guest else {
                        return (.error(error.message), await appStatusTask)
                    }
                    guard let nextRequestId = await signOutIfCurrent(requestId) else {
                        return (.loading, await appStatusTask)
                    }
                    requestId = nextRequestId
                    userDefaults.saveDefaultFestivalId(festivalResponse.festival.id)
                    userDefaults.saveDefaultDistrictId(nil)
                    if let appState {
                        appState.withLock { $0 = AppState(festivalPack: festivalResponse, sessionId: requestId) }
                    }
                    return (.festival(.guest), await appStatusTask)
                case .festivalFailed(let error), .editionMismatch(let error):
                    throw error
                }
            }

            let response = try await dataFetcher.launchFestival(festivalId: selectedFestivalId)
            guard await sessionCoordinator.isCurrent(requestId) else {
                return (.loading, await appStatusTask)
            }
            if !response.isLoginAllowed {
                guard let nextRequestId = await signOutIfCurrent(requestId) else {
                    return (.loading, await appStatusTask)
                }
                requestId = nextRequestId
                userRole = .guest
                userDefaults.saveDefaultDistrictId(nil)
                userDefaults.saveDefaultFestivalId(response.festival.id)
            }
            if let appState {
                appState.withLock {
                    $0 = AppState(
                        festivalPack: response,
                        sessionId: requestId
                    )
                }
            }
            return (.festival(userRole), await appStatusTask)
        } catch {
            let appError = error.asAppError
            guard await sessionCoordinator.isCurrent(requestId) else {
                return (.loading, await appStatusTask)
            }
            if isBackendUnauthorized(appError), userRole != .guest, let festivalId {
                guard let nextRequestId = await signOutIfCurrent(requestId) else {
                    return (.loading, await appStatusTask)
                }
                requestId = nextRequestId
                userDefaults.saveDefaultDistrictId(nil)
                do {
                    let festivalResponse = try await dataFetcher.launchFestival(festivalId: festivalId)
                    guard await sessionCoordinator.isCurrent(requestId) else {
                        return (.loading, await appStatusTask)
                    }
                    userDefaults.saveDefaultFestivalId(festivalResponse.festival.id)
                    if let appState {
                        appState.withLock {
                            $0 = AppState(festivalPack: festivalResponse, sessionId: requestId)
                        }
                    }
                    return (.festival(.guest), await appStatusTask)
                } catch {
                    let fallbackError = error.asAppError
                    guard await sessionCoordinator.isCurrent(requestId) else {
                        return (.loading, await appStatusTask)
                    }
                    if shouldResetSelections(after: fallbackError) {
                        userDefaults.saveDefaultFestivalId(nil)
                        userDefaults.saveDefaultDistrictId(nil)
                        appState?.withLock { $0 = nil }
                        return (.onboarding, await appStatusTask)
                    }
                    return (.error(fallbackError.message), await appStatusTask)
                }
            }
            if shouldResetSelections(after: appError) {
                userDefaults.saveDefaultFestivalId(nil)
                userDefaults.saveDefaultDistrictId(nil)
                appState?.withLock { $0 = nil }
                return (.onboarding, await appStatusTask)
            }
            return (.error(appError.message), await appStatusTask)
        }
    }

    private func shouldResetSelections(after error: AppError) -> Bool {
        if case .be(.notFound) = error { return true }
        return false
    }

    private func signOutIfCurrent(_ requestId: UUID) async -> UUID? {
        guard let nextRequestId = await sessionCoordinator.beginSession(ifCurrent: requestId) else {
            return nil
        }
        try? await authProvider.signOut()
        guard await sessionCoordinator.isCurrent(nextRequestId) else { return nil }
        return nextRequestId
    }
}

enum LaunchSceneUseCaseKey: DependencyKey {
    static let liveValue: any LaunchSceneUseCaseProtocol = LaunchSceneUseCase()
}
