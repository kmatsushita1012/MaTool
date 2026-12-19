import CoreLocation
import Dependencies
import Foundation
import Shared
import Testing
@testable import iOSApp

// Every test explicitly installs these spies. Production dependency keys remain unchanged.
extension DependencyValues {
    mutating func installTestSpies() {
        self.locationUsecase = LocationUsecaseSpy()
        self[MapLocationProviderKey.self] = MapLocationProviderSpy()
        self[BroadcastLocationProviderKey.self] = BroadcastLocationProviderSpy()
        self[HTTPClientKey.self] = HTTPClientSpy()
        self[AuthenticationExpiredEventClientKey.self] = AuthenticationExpiredEventClientSpy()
        self[FetchDistrictUseCaseKey.self] = FetchDistrictUseCaseSpy()
        self[FetchFestivalListUseCaseKey.self] = FetchFestivalListUseCaseSpy(festivals: [])
        self[GetSceneSelectionUseCaseKey.self] = GetSceneSelectionUseCaseSpy(
            selection: SceneSelection(festivalId: nil, districtId: nil)
        )
        self[LaunchSceneUseCaseKey.self] = LaunchSceneUseCaseSpy()
        self[SignOutUseCaseKey.self] = SignOutUseCaseSpy()
        self[LoadDistrictStateUseCaseKey.self] = UnconfiguredLoadDistrictStateUseCaseSpy()
        self[SceneDataFetcherKey.self] = UnconfiguredSceneDataFetcherSpy()
        self[PublicMapAdUsecaseKey.self] = PublicMapAdUsecaseSpy()
        self[StoreAdBannerUsecaseKey.self] = StoreAdBannerUsecaseSpy()
        self[StoreCreditUsecaseKey.self] = StoreCreditUsecaseSpy()
        self[SponsorshipUsecaseKey.self] = SponsorshipUsecaseSpy()
        self[StoreKitClientKey.self] = StoreKitClientSpy()
        self[SponsorshipDataFetcherKey.self] = SponsorshipDataFetcherSpy()
        self[StoreAdImpressionQueueClientKey.self] = StoreAdImpressionQueueClientSpy()
        self[UserDefaltsManagerKey.self] = DefaultUserDefaultsSpy()
        self.authProvider = AuthProviderSpy().client
        self[ImageCacheClientKey.self] = ImageCacheClientSpy()
        self[PhotoLibraryClientKey.self] = UnconfiguredPhotoLibraryClientSpy()
        self.loadPhotoLibraryImageUseCase = LoadPhotoLibraryImageUseCase()
        self[ImageJPEGProcessingClientKey.self] = UnconfiguredImageJPEGProcessingClientSpy()
        self[ImageUploadDataFetcherKey.self] = UnconfiguredImageUploadDataFetcherSpy()
        self[S3ImageUploadClientKey.self] = UnconfiguredS3ImageUploadClientSpy()
        self[UploadImageUseCaseKey.self] = UnconfiguredUploadImageUseCaseSpy()
        self[SaveFestivalUseCaseKey.self] = UnconfiguredSaveFestivalUseCaseSpy()
        self[SaveDistrictPackUseCaseKey.self] = UnconfiguredSaveDistrictPackUseCaseSpy()
        self[AppStatusClientKey.self] = AppStatusClientSpy()
        self[AppVersionUseCaseKey.self] = AppVersionUseCaseSpy()
        self.editionUseCase = EditionUseCase()
        #if DEBUG
            self.debugAPISettingsUseCase = DebugAPISettingsUseCase()
        #endif
        self.publicMapBannerAdUseCase = PublicMapBannerAdUseCase()
        self[AdManagerKey.self] = AdManagerSpy()
        self[SceneSessionCoordinatorKey.self] = SceneSessionCoordinatorSpy()
        self.values = .testFixture
    }
}

extension ConstantValues {
    static let testFixture = Self(
        apiBaseUrl: "",
        appStatusUrl: "",
        defaultFestivalKey: "region",
        defaultDistrictKey: "district",
        loginIdKey: "login",
        hasLaunchedBeforeKey: "hasLaunchedBefore",
        userGuideUrl: "",
        contactURL: "",
        isLiquidGlassEnabled: false,
        admobAppId: nil,
        publicMapInterstitialAdUnitId: nil,
        publicMapBannerAdUnitId: nil,
        storeCreditProductId500: "credit-500",
        storeCreditProductId1000: "credit-1000"
    )
}

enum SpyInvocationError: Error {
    case unexpected(String)
}

actor AuthenticationExpiredEventClientSpy: AuthenticationExpiredEventClientProtocol {
    private(set) var publishedFingerprints: [String] = []

    func events() async -> AsyncStream<AuthenticationExpiredEvent> {
        AsyncStream { $0.finish() }
    }

    func publish(accessToken: String) async {
        publishedFingerprints.append(AuthenticationExpiredEvent.fingerprint(for: accessToken))
    }
}

actor MapLocationProviderSpy: MapLocationProviderProtocol {
    private(set) var isTracking = false
    private(set) var permissionRequests = 0
    private(set) var trackingStarts = 0
    private(set) var trackingStops = 0

    func requestPermission() async { permissionRequests += 1 }
    func startTracking() async {
        trackingStarts += 1
        isTracking = true
    }
    func stopTracking() async {
        trackingStops += 1
        isTracking = false
    }
    func getLocation() async -> AsyncValue<CLLocation> { .loading }
}

actor BroadcastLocationProviderSpy: BroadcastLocationProviderProtocol {
    private(set) var isTracking = false
    private(set) var permissionRequests = 0
    private(set) var trackingStarts = 0
    private(set) var trackingStops = 0
    var authorization: CLAuthorizationStatus = .notDetermined
    var servicesEnabled = false
    private var onAlwaysAuthorizationRequest: (@Sendable () async -> Void)?
    private var trackingCallback: ((AsyncValue<CLLocation>) async -> Void)?

    func setServicesEnabled(_ enabled: Bool) { servicesEnabled = enabled }
    func emitTrackingUpdate(_ result: AsyncValue<CLLocation>) async {
        await trackingCallback?(result)
    }

    init(authorizationStatus: CLAuthorizationStatus = .notDetermined) {
        authorization = authorizationStatus
    }

    var startTrackingCallCount: Int { trackingStarts }

    func requestPermission(onAlwaysAuthorizationRequest: @escaping @Sendable () async -> Void) async {
        permissionRequests += 1
        self.onAlwaysAuthorizationRequest = onAlwaysAuthorizationRequest
    }
    func notifyAlwaysAuthorizationRequest() async {
        await onAlwaysAuthorizationRequest?()
    }
    func authorizationStatus() async -> CLAuthorizationStatus { authorization }
    func startTracking(onUpdate: ((AsyncValue<CLLocation>) async -> Void)?) async {
        trackingStarts += 1
        isTracking = true
        trackingCallback = onUpdate
    }
    func stopTracking() async {
        trackingStops += 1
        isTracking = false
    }
    func getLocation() async -> AsyncValue<CLLocation> { .loading }
    func isAlwaysAuthorized() async -> Bool { authorization == .authorizedAlways }
    func isLocationServicesEnabled() async -> Bool { servicesEnabled }
}

actor HTTPClientSpy: HTTPClientProtocol {
    private(set) var calls: [String] = []
    private(set) var postCalls: [HTTPPostCall] = []
    private let responseData: Data?

    init(responseData: Data? = nil) {
        self.responseData = responseData
    }

    private func unexpected(_ operation: String, path: String) -> SpyInvocationError {
        let call = "\(operation) \(path)"
        calls.append(call)
        Issue.record("HTTPClientSpy: unexpected request \(call)")
        return .unexpected(call)
    }

    func request<Response: Decodable, Body: Encodable>(
        path: String, method: String, query: [String: Any], body: Body?,
        accessToken: String?, isCache: Bool
    ) async throws -> Response {
        throw unexpected(method, path: path)
    }

    func request<Response: Decodable>(
        path: String, method: String, query: [String: Any],
        accessToken: String?, isCache: Bool
    ) async throws -> Response {
        throw unexpected(method, path: path)
    }

    func get<Response: Decodable>(
        path: String, query: [String: Any], accessToken: String?, isCache: Bool
    ) async throws -> Response {
        throw unexpected("GET", path: path)
    }

    func post<Response: Decodable, Body: Encodable>(
        path: String, body: Body, query: [String: Any], accessToken: String?
    ) async throws -> Response {
        calls.append("POST \(path)")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let bodyData = try encoder.encode(body)
        postCalls.append(HTTPPostCall(path: path, body: bodyData, accessToken: accessToken))
        guard let responseData else {
            throw unexpected("POST", path: path)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(Response.self, from: responseData)
    }

    func post<Body: Encodable>(
        path: String, body: Body, query: [String: Any], accessToken: String?
    ) async throws {
        calls.append("POST \(path)")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        postCalls.append(
            HTTPPostCall(
                path: path,
                body: try encoder.encode(body),
                accessToken: accessToken
            ))
    }

    func put<Response: Decodable, Body: Encodable>(
        path: String, body: Body, query: [String: Any], accessToken: String?
    ) async throws -> Response {
        throw unexpected("PUT", path: path)
    }

    func delete<Response: Decodable>(
        path: String, query: [String: Any], accessToken: String?
    ) async throws -> Response {
        throw unexpected("DELETE", path: path)
    }

    func delete(path: String, query: [String: Any], accessToken: String?) async throws {
        throw unexpected("DELETE", path: path)
    }
}

struct HTTPPostCall: Equatable, Sendable {
    let path: String
    let body: Data
    let accessToken: String?
}

actor AuthProviderSpy {
    private(set) var calls: [String] = []

    private func unexpected(_ name: String) -> SpyInvocationError {
        calls.append(name)
        Issue.record("AuthProviderSpy: unexpected call \(name)")
        return .unexpected(name)
    }

    nonisolated var client: AuthProvider {
        AuthProvider(
            initialize: { throw SpyInvocationError.unexpected("AuthProvider.initialize") },
            signIn: { _, _ in throw await self.unexpected("signIn") },
            confirmSignIn: { _ in throw await self.unexpected("confirmSignIn") },
            getUserRole: { throw await self.unexpected("getUserRole") },
            getTokens: { throw await self.unexpected("getTokens") },
            signOut: { throw await self.unexpected("signOut") },
            changePassword: { _, _ in throw await self.unexpected("changePassword") },
            resetPassword: { _ in throw await self.unexpected("resetPassword") },
            confirmResetPassword: { _, _, _ in throw await self.unexpected("confirmResetPassword") },
            updateEmail: { _ in throw await self.unexpected("updateEmail") },
            confirmUpdateEmail: { _ in throw await self.unexpected("confirmUpdateEmail") }
        )
    }
}

final class AuthProviderInitializeSpy: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var callCount: Int { lock.withLock { count } }

    func record() {
        lock.withLock { count += 1 }
    }
}

actor AuthProviderRoleLookupSpy {
    private let role: UserRole
    private var calls = 0

    init(role: UserRole) {
        self.role = role
    }

    func call() -> UserRole {
        calls += 1
        return role
    }

    func callCount() -> Int {
        calls
    }
}

final class SponsorshipDefaultsSpy: DefaultUserDefaultsSpy, @unchecked Sendable {
    private let dataLock = NSLock()
    private var drafts: [SponsorshipPurchaseDraft] = []
    override func loadSponsorshipPurchaseDrafts() throws -> [SponsorshipPurchaseDraft] { dataLock.withLock { drafts } }
    override func saveSponsorshipPurchaseDrafts(_ value: [SponsorshipPurchaseDraft]) throws {
        dataLock.withLock { drafts = value }
    }
}

class DefaultUserDefaultsSpy: UserDefalutsManagerProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var festivalId: String?
    private var districtId: String?
    private var alwaysPermissionRequested = false
    private var sponsorshipCreditsCaches: [Festival.ID: SponsorshipCreditsCache] = [:]
    #if DEBUG
        private var storedDebugAPIEnvironment: DebugAPIEnvironment?
        private var storedDebugAPICustomStage: String?
    #endif
    private var recorded: [String] = []

    init(
        festivalId: String? = nil,
        districtId: String? = nil,
        hasRequestedAlwaysLocationPermission: Bool = false
    ) {
        self.festivalId = festivalId
        self.districtId = districtId
        alwaysPermissionRequested = hasRequestedAlwaysLocationPermission
    }

    var calls: [String] { lock.withLock { recorded } }
    func loadSponsorshipPurchaseDrafts() throws -> [SponsorshipPurchaseDraft] { [] }
    func saveSponsorshipPurchaseDrafts(_ value: [SponsorshipPurchaseDraft]) throws {}
    func loadSponsorshipCreditsCache(festivalId: Festival.ID) throws -> SponsorshipCreditsCache? {
        lock.withLock { sponsorshipCreditsCaches[festivalId] }
    }
    func saveSponsorshipCreditsCache(_ value: SponsorshipCreditsCache) throws {
        lock.withLock { sponsorshipCreditsCaches[value.festivalId] = value }
    }
    func deleteSponsorshipCreditsCache(festivalId: Festival.ID, editionId: Edition.ID) {
        lock.withLock {
            if sponsorshipCreditsCaches[festivalId]?.editionId == editionId {
                sponsorshipCreditsCaches[festivalId] = nil
            }
        }
    }
    var defaultFestivalId: String? { lock.withLock { festivalId } }
    var defaultDistrictId: String? { lock.withLock { districtId } }
    var hasRequestedAlwaysLocationPermission: Bool { lock.withLock { alwaysPermissionRequested } }
    #if DEBUG
        var debugAPIEnvironment: DebugAPIEnvironment? { lock.withLock { storedDebugAPIEnvironment } }
        var debugAPICustomStage: String? { lock.withLock { storedDebugAPICustomStage } }
    #endif

    func saveDefaultFestivalId(_ value: String?) {
        lock.withLock {
            recorded.append("saveFestival")
            festivalId = value
        }
    }
    func saveDefaultDistrictId(_ value: String?) {
        lock.withLock {
            recorded.append("saveDistrict")
            districtId = value
        }
    }
    func saveHasRequestedAlwaysLocationPermission(_ value: Bool) {
        lock.withLock {
            recorded.append("saveAlwaysPermission")
            alwaysPermissionRequested = value
        }
    }
    #if DEBUG
        func saveDebugAPIEnvironment(_ value: DebugAPIEnvironment?) {
            lock.withLock {
                recorded.append("saveDebugAPIEnvironment")
                storedDebugAPIEnvironment = value
            }
        }
        func saveDebugAPICustomStage(_ value: String?) {
            lock.withLock {
                recorded.append("saveDebugAPICustomStage")
                storedDebugAPICustomStage = value
            }
        }
    #endif
}

actor ImageCacheClientSpy: ImageCacheClientProtocol {
    private(set) var requests: [[String?]] = []
    private(set) var preloadedPaths: [String] = []

    private let failsSinglePathPreload: Bool

    init(failsSinglePathPreload: Bool = false) {
        self.failsSinglePathPreload = failsSinglePathPreload
    }

    func preload(paths: [String?]) async { requests.append(paths) }

    func preload(path: String) async throws {
        preloadedPaths.append(path)
        if failsSinglePathPreload {
            throw ImageCacheClientError.invalidURL
        }
    }
}

actor StoreAdImpressionQueueClientSpy: StoreAdImpressionQueueClientProtocol {
    private(set) var requests: [ImpressionReportRequest] = []

    func enqueue(_ request: ImpressionReportRequest) async {
        requests.append(request)
    }
}

actor AppStatusClientSpy: AppStatusClientProtocol {
    private(set) var requestedVersions: [String] = []
    nonisolated func currentVersion() -> String { "0.0.0" }
    func checkStatus() async -> StatusCheckResult? {
        requestedVersions.append("current")
        return nil
    }
    func checkStatus(currentVersion: String) async -> StatusCheckResult? {
        requestedVersions.append(currentVersion)
        return nil
    }
}

final class AdManagerSpy: AdManagerProtocol, @unchecked Sendable {
    let isEnabled: Bool
    @MainActor private(set) var calls: [String] = []
    init(isEnabled: Bool = false) { self.isEnabled = isEnabled }
    @MainActor func configureIfNeeded() { calls.append("configure") }
    @MainActor func preloadInterstitial(for placement: AdPlacement) { calls.append("preload") }
    @MainActor func presentInterstitial(for placement: AdPlacement) { calls.append("present") }
}

actor SceneSessionCoordinatorSpy: SceneSessionCoordinatorProtocol {
    private var sessionId: UUID
    private(set) var sessionStarts = 0
    private let currentSessionOverride: Bool?

    init(isCurrent: Bool? = nil, sessionId: UUID = UUID()) {
        currentSessionOverride = isCurrent
        self.sessionId = sessionId
    }

    func beginSession() -> UUID {
        sessionStarts += 1
        sessionId = UUID()
        return sessionId
    }
    func beginSession(ifCurrent id: UUID) -> UUID? {
        guard currentSessionOverride ?? (sessionId == id) else { return nil }
        return beginSession()
    }
    func isCurrent(_ id: UUID) -> Bool { currentSessionOverride ?? (sessionId == id) }
}

actor FetchFestivalListUseCaseSpy: FetchFestivalListUseCaseProtocol {
    let festivals: [Festival]
    private(set) var callCount = 0

    init(festivals: [Festival]) { self.festivals = festivals }

    func callAsFunction() async throws -> [Festival] {
        callCount += 1
        return festivals
    }
}

// A deterministic unit-test double for LocationTrackingFeature side effects.
actor LocationUsecaseSpy: LocationUsecaseProtocol {
    private(set) var permissionRequestCount = 0
    private(set) var stoppedIDs: [String] = []
    private(set) var errors: [AppError] = []

    func prepareTracking() async -> LocationTrackingPreparation {
        LocationTrackingPreparation(isTracking: false, interval: nil, permissionState: await locationPermissionState())
    }
    func getLocationHistory() async -> [Status] { [] }
    func historyStream() async -> AsyncStream<[Status]> { AsyncStream { $0.finish() } }
    func requestPermission() async { permissionRequestCount += 1 }
    func locationPermissionState() async -> LocationPermissionState {
        LocationPermissionState(authorizationStatus: .notDetermined, hasRequestedAlwaysLocationPermission: false)
    }
    func start(id: String, interval: Int) async -> LocationTrackingStartResult {
        .permissionRequired(await locationPermissionState())
    }
    func stop(id: String) async { stoppedIDs.append(id) }
    func getLocation() async -> AsyncValue<CLLocation> { .loading }
    func locationUpdateStream() async -> AsyncStream<FloatLocation> { AsyncStream { $0.finish() } }
    func recordLocationUpdate(_ location: FloatLocation) async {}
    func recordLocationDelete() async {}
    func recordLocationError(_ error: AppError) async { errors.append(error) }
}
