import ComposableArchitecture
import Dependencies
import Foundation
import OSLog
import Shared

private let signInUseCaseLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "MaTool", category: "SignInUseCase")

protocol SignInUseCaseProtocol: Sendable {
    func callAsFunction(
        username: String,
        password: String,
        appState: Shared<AppState?>?
    ) async throws -> SignInState
}

struct SignInUseCase: SignInUseCaseProtocol {
    @Dependency(SceneDataFetcherKey.self) private var dataFetcher
    @Dependency(SceneSessionCoordinatorKey.self) private var sessionCoordinator
    @Dependency(\.authProvider) private var authProvider
    @Dependency(UserDefaltsManagerKey.self) private var userDefaults

    func callAsFunction(
        username: String,
        password: String,
        appState: Shared<AppState?>?
    ) async throws -> SignInState {
        signInUseCaseLogger.info("beginSession: started")
        var requestId = await sessionCoordinator.beginSession()
        signInUseCaseLogger.info("beginSession: completed")
        appState?.withLock { $0 = nil }
        // Clear any stale Cognito session before starting a new sign-in attempt.
        signInUseCaseLogger.info("preSignOut: started")
        do {
            try await authProvider.signOut()
            signInUseCaseLogger.info("preSignOut: completed")
        } catch {
            // A stale-session cleanup failure has historically not blocked a new sign-in.
            signInUseCaseLogger.error(
                "preSignOut: ignored failure (\(String(reflecting: type(of: error)), privacy: .public))")
        }
        guard await sessionCoordinator.isCurrent(requestId) else { throw CancellationError() }
        signInUseCaseLogger.info("authProvider.signIn: started")
        let signInResponse = try await authProvider.signIn(username, password)
        signInUseCaseLogger.info("authProvider.signIn: completed")
        guard await sessionCoordinator.isCurrent(requestId) else { throw CancellationError() }
        var didSignOut = false
        var result: SignInState
        switch signInResponse {
        case .newPasswordRequired:
            result = .newPasswordRequired
        case .success:
            let userRole: UserRole
            do {
                signInUseCaseLogger.info("authProvider.getUserRole: started")
                userRole = try await authProvider.getUserRole()
                signInUseCaseLogger.info("authProvider.getUserRole: completed")
            } catch {
                signInUseCaseLogger.error(
                    "authProvider.getUserRole: failed; signing out (\(String(reflecting: type(of: error)), privacy: .public))"
                )
                guard let nextRequestId = await signOutIfCurrent(requestId) else {
                    throw CancellationError()
                }
                requestId = nextRequestId
                throw error
            }
            result = .signedIn(userRole)
        }
        do {
            switch result {
            case .signedIn(.headquarter(let festivalId)):
                let dataFetcher = self.dataFetcher
                signInUseCaseLogger.info("launchFestival(headquarter): started")
                let response = try await withTimeout(seconds: 30) {
                    try await dataFetcher.launchFestival(festivalId: festivalId)
                }
                signInUseCaseLogger.info("launchFestival(headquarter): completed")
                guard await sessionCoordinator.isCurrent(requestId) else { throw CancellationError() }
                if !response.isLoginAllowed {
                    guard let nextRequestId = await signOutIfCurrent(requestId) else {
                        throw CancellationError()
                    }
                    requestId = nextRequestId
                    didSignOut = true
                    result = .notAllowed
                    userDefaults.saveDefaultDistrictId(nil)
                    userDefaults.saveDefaultFestivalId(response.festival.id)
                    appState?.withLock {
                        $0 = AppState(festivalPack: response, sessionId: requestId)
                    }
                } else {
                    appState?.withLock {
                        $0 = AppState(festivalPack: response, sessionId: requestId)
                    }
                    userDefaults.saveDefaultDistrictId(nil)
                    userDefaults.saveDefaultFestivalId(festivalId)
                }
            case .signedIn(.district(let districtId)):
                let dataFetcher = self.dataFetcher
                signInUseCaseLogger.info("launchFestival/launchDistrict(district): started")
                let resolution = try await withTimeout(seconds: 30) {
                    await resolveLaunchPacks(
                        districtID: districtId,
                        using: dataFetcher,
                        shouldLoadDistrict: { pack in
                            pack.isLoginAllowed && pack.districts.contains { $0.id == districtId }
                        }
                    )
                }
                signInUseCaseLogger.info("launchFestival/launchDistrict(district): completed")
                guard await sessionCoordinator.isCurrent(requestId) else { throw CancellationError() }
                switch resolution {
                case .available(let festivalResponse, let districtResponse):
                    appState?.withLock {
                        $0 = AppState(
                            festivalPack: festivalResponse,
                            districtPack: districtResponse,
                            districtId: districtId,
                            sessionId: requestId
                        )
                    }
                    userDefaults.saveDefaultFestivalId(festivalResponse.festival.id)
                    userDefaults.saveDefaultDistrictId(districtId)
                case .festivalOnly(let festivalResponse):
                    guard let nextRequestId = await signOutIfCurrent(requestId) else {
                        throw CancellationError()
                    }
                    requestId = nextRequestId
                    didSignOut = true
                    result = .notAllowed
                    installGuestFestival(festivalResponse, requestId: requestId, appState: appState)
                case .districtFailed(let festivalResponse, let error):
                    guard isBackendUnauthorized(error) else { throw error }
                    guard let nextRequestId = await signOutIfCurrent(requestId) else {
                        throw CancellationError()
                    }
                    requestId = nextRequestId
                    didSignOut = true
                    result = .notAllowed
                    installGuestFestival(festivalResponse, requestId: requestId, appState: appState)
                case .festivalFailed(let error):
                    guard isBackendUnauthorized(error) else { throw error }
                    guard let nextRequestId = await signOutIfCurrent(requestId) else {
                        throw CancellationError()
                    }
                    requestId = nextRequestId
                    didSignOut = true
                    let guestFestival = try await withTimeout(seconds: 30) {
                        try await dataFetcher.launchFestival(districtId: districtId)
                    }
                    guard await sessionCoordinator.isCurrent(requestId) else { throw CancellationError() }
                    result = .notAllowed
                    installGuestFestival(guestFestival, requestId: requestId, appState: appState)
                case .editionMismatch(let error):
                    throw error
                }
            case .signedIn(.guest), .signedIn(.advertiser), .newPasswordRequired, .notAllowed:
                break
            }
        } catch {
            if isBackendUnauthorized(error.asAppError), !didSignOut {
                guard let nextRequestId = await signOutIfCurrent(requestId) else {
                    throw CancellationError()
                }
                requestId = nextRequestId
            }
            throw error
        }
        signInUseCaseLogger.info("sign-in use case: completed")
        return result
    }

    private func installGuestFestival(
        _ festivalPack: LaunchFestivalPack,
        requestId: UUID,
        appState: Shared<AppState?>?
    ) {
        userDefaults.saveDefaultFestivalId(festivalPack.festival.id)
        userDefaults.saveDefaultDistrictId(nil)
        appState?.withLock {
            $0 = AppState(festivalPack: festivalPack, sessionId: requestId)
        }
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

enum SignInUseCaseKey: DependencyKey {
    static let liveValue: any SignInUseCaseProtocol = SignInUseCase()
}
