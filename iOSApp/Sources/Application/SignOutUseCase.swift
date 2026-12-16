import ComposableArchitecture
import Dependencies
import Foundation
import Shared

protocol SignOutUseCaseProtocol: Sendable {
    func callAsFunction(appState: Shared<AppState?>) async throws -> LaunchState
    func forceSignOut(
        appState: Shared<AppState?>,
        expectedSessionId: UUID,
        accessTokenFingerprint: String
    ) async -> ForcedSignOutResult
}

extension SignOutUseCaseProtocol {
    func forceSignOut(
        appState: Shared<AppState?>,
        expectedSessionId: UUID,
        accessTokenFingerprint: String
    ) async -> ForcedSignOutResult {
        .ignored
    }
}

enum ForcedSignOutResult: Equatable, Sendable {
    case completed(LaunchState)
    case ignored
}

struct SignOutUseCase: SignOutUseCaseProtocol {
    @Dependency(SceneDataFetcherKey.self) private var dataFetcher
    @Dependency(SceneSessionCoordinatorKey.self) private var sessionCoordinator
    @Dependency(\.authProvider) private var authProvider
    @Dependency(UserDefaltsManagerKey.self) private var userDefaults
    @Dependency(\.locationUsecase) private var locationUsecase

    func callAsFunction(appState: Shared<AppState?>) async throws -> LaunchState {
        try await authProvider.signOut()

        let activeDistrictId =
            appState.wrappedValue?.districtState?.districtId
            ?? userDefaults.defaultDistrictId
        if let activeDistrictId {
            await locationUsecase.stop(id: activeDistrictId)
        }

        let requestId = await sessionCoordinator.beginSession()
        appState.withLock { $0 = nil }

        guard let festivalId = userDefaults.defaultFestivalId else {
            return .onboarding
        }

        do {
            if let districtId = userDefaults.defaultDistrictId {
                let resolution = await resolveLaunchPacks(
                    districtID: districtId,
                    using: dataFetcher,
                    shouldLoadDistrict: { pack in
                        pack.isLoginAllowed && pack.districts.contains { $0.id == districtId }
                    }
                )
                guard await sessionCoordinator.isCurrent(requestId) else {
                    return .loading
                }

                switch resolution {
                case .available(let festivalPack, let districtPack):
                    appState.withLock {
                        $0 = AppState(
                            festivalPack: festivalPack,
                            districtPack: districtPack,
                            districtId: districtId,
                            sessionId: requestId
                        )
                    }
                    return .district(.guest, districtPack.currentRouteId)
                case .festivalOnly(let festivalPack):
                    userDefaults.saveDefaultFestivalId(festivalPack.festival.id)
                    userDefaults.saveDefaultDistrictId(nil)
                    appState.withLock { $0 = AppState(festivalPack: festivalPack, sessionId: requestId) }
                    return .festival(.guest)
                case .festivalFailed(let error), .districtFailed(_, let error), .editionMismatch(let error):
                    throw error
                }
            }

            let festivalPack = try await dataFetcher.launchFestival(festivalId: festivalId)
            guard await sessionCoordinator.isCurrent(requestId) else {
                return .loading
            }

            if !festivalPack.isLoginAllowed {
                userDefaults.saveDefaultDistrictId(nil)
            }
            userDefaults.saveDefaultFestivalId(festivalPack.festival.id)

            appState.withLock {
                $0 = AppState(
                    festivalPack: festivalPack,
                    sessionId: requestId
                )
            }
            return .festival(.guest)
        } catch {
            guard await sessionCoordinator.isCurrent(requestId) else {
                return .loading
            }

            let appError = error.asAppError
            if case .be(.notFound) = appError {
                userDefaults.saveDefaultFestivalId(nil)
                userDefaults.saveDefaultDistrictId(nil)
                appState.withLock { $0 = nil }
                return .onboarding
            }
            return .error(appError.message)
        }
    }

    func forceSignOut(
        appState: Shared<AppState?>,
        expectedSessionId: UUID,
        accessTokenFingerprint: String
    ) async -> ForcedSignOutResult {
        guard let activeAppState = appState.wrappedValue,
            activeAppState.sessionId == expectedSessionId,
            await sessionCoordinator.isCurrent(expectedSessionId)
        else {
            return .ignored
        }

        guard let currentAccessToken = try? await authProvider.getTokens(),
            AuthenticationExpiredEvent.fingerprint(for: currentAccessToken) == accessTokenFingerprint
        else {
            return .ignored
        }
        guard let requestId = await sessionCoordinator.beginSession(ifCurrent: expectedSessionId) else {
            return .ignored
        }

        let activeDistrictId =
            activeAppState.districtState?.districtId
            ?? userDefaults.defaultDistrictId
        try? await authProvider.signOut()
        guard await sessionCoordinator.isCurrent(requestId) else { return .ignored }
        if let activeDistrictId {
            await locationUsecase.stop(id: activeDistrictId)
        }
        guard await sessionCoordinator.isCurrent(requestId) else { return .ignored }
        let installedFestivalId = appState.withLock { value -> Festival.ID? in
            guard let existing = value, existing.sessionId == expectedSessionId else { return nil }
            value = AppState(festivalState: existing.festivalState, sessionId: requestId)
            return existing.festivalState.festival.id
        }
        guard let installedFestivalId else { return .ignored }
        userDefaults.saveDefaultFestivalId(installedFestivalId)
        userDefaults.saveDefaultDistrictId(nil)
        return .completed(.festival(.guest))
    }
}

enum SignOutUseCaseKey: DependencyKey {
    static let liveValue: any SignOutUseCaseProtocol = SignOutUseCase()
}
