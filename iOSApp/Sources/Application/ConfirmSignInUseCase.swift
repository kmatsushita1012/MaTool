import ComposableArchitecture
import Dependencies
import Foundation
import Shared

protocol ConfirmSignInUseCaseProtocol: Sendable {
    func callAsFunction(password: String, appState: Shared<AppState?>?) async throws -> ConfirmSignInState
}

struct ConfirmSignInUseCase: ConfirmSignInUseCaseProtocol {
    @Dependency(SceneDataFetcherKey.self) private var dataFetcher
    @Dependency(SceneSessionCoordinatorKey.self) private var sessionCoordinator
    @Dependency(\.authProvider) private var authProvider
    @Dependency(UserDefaltsManagerKey.self) private var userDefaults

    func callAsFunction(password: String, appState: Shared<AppState?>?) async throws -> ConfirmSignInState {
        var requestId = await sessionCoordinator.beginSession()
        appState?.withLock { $0 = nil }
        let role: UserRole
        do {
            try await authProvider.confirmSignIn(password)
            role = try await authProvider.getUserRole()
        } catch {
            guard await signOutIfCurrent(requestId) != nil else { throw CancellationError() }
            throw error
        }
        guard await sessionCoordinator.isCurrent(requestId) else { throw CancellationError() }
        var didSignOut = false
        do {
            switch role {
            case .headquarter(let festivalId):
                let response = try await dataFetcher.launchFestival(festivalId: festivalId)
                guard await sessionCoordinator.isCurrent(requestId) else { throw CancellationError() }
                if !response.isLoginAllowed {
                    guard let nextRequestId = await signOutIfCurrent(requestId) else {
                        throw CancellationError()
                    }
                    requestId = nextRequestId
                    didSignOut = true
                    installGuestFestival(response, requestId: requestId, appState: appState)
                    return .notAllowed
                }
                if let appState {
                    appState.withLock { $0 = AppState(festivalPack: response, sessionId: requestId) }
                }
                userDefaults.saveDefaultDistrictId(nil)
                userDefaults.saveDefaultFestivalId(festivalId)
            case .district(let districtId):
                let resolution = await resolveLaunchPacks(
                    districtID: districtId,
                    using: dataFetcher,
                    shouldLoadDistrict: { pack in
                        pack.isLoginAllowed && pack.districts.contains { $0.id == districtId }
                    }
                )
                guard await sessionCoordinator.isCurrent(requestId) else { throw CancellationError() }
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
                    userDefaults.saveDefaultFestivalId(festivalResponse.festival.id)
                    userDefaults.saveDefaultDistrictId(districtId)
                case .festivalOnly(let festivalResponse):
                    guard let nextRequestId = await signOutIfCurrent(requestId) else {
                        throw CancellationError()
                    }
                    requestId = nextRequestId
                    didSignOut = true
                    installGuestFestival(festivalResponse, requestId: requestId, appState: appState)
                    return .notAllowed
                case .districtFailed(let festivalResponse, let error):
                    guard isBackendUnauthorized(error) else { throw error }
                    guard let nextRequestId = await signOutIfCurrent(requestId) else {
                        throw CancellationError()
                    }
                    requestId = nextRequestId
                    didSignOut = true
                    installGuestFestival(festivalResponse, requestId: requestId, appState: appState)
                    return .notAllowed
                case .festivalFailed(let error):
                    guard isBackendUnauthorized(error) else { throw error }
                    guard let nextRequestId = await signOutIfCurrent(requestId) else {
                        throw CancellationError()
                    }
                    requestId = nextRequestId
                    didSignOut = true
                    let guestFestival = try await dataFetcher.launchFestival(districtId: districtId)
                    guard await sessionCoordinator.isCurrent(requestId) else { throw CancellationError() }
                    installGuestFestival(guestFestival, requestId: requestId, appState: appState)
                    return .notAllowed
                case .editionMismatch(let error):
                    throw error
                }
            case .guest, .advertiser:
                return .signedIn(role)
            }
            return .signedIn(role)
        } catch {
            if isBackendUnauthorized(error.asAppError), !didSignOut {
                _ = await signOutIfCurrent(requestId)
            }
            throw error
        }
    }

    private func installGuestFestival(
        _ festivalPack: LaunchFestivalPack,
        requestId: UUID,
        appState: Shared<AppState?>?
    ) {
        userDefaults.saveDefaultFestivalId(festivalPack.festival.id)
        userDefaults.saveDefaultDistrictId(nil)
        appState?.withLock { $0 = AppState(festivalPack: festivalPack, sessionId: requestId) }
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

enum ConfirmSignInUseCaseKey: DependencyKey {
    static let liveValue: any ConfirmSignInUseCaseProtocol = ConfirmSignInUseCase()
}
