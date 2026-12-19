import Foundation
import Shared
@testable import iOSApp

actor SponsorshipDataFetcherSpy: SponsorshipDataFetcherProtocol {
    enum Call: Equatable, Sendable {
        case publicSponsorships(Festival.ID)
        case availability(Festival.ID)
        case advertiserSponsorships
        case advertiserPurchases
        case claim(Festival.ID, String, String)
        case lookup(String)
        case entitlement(Festival.ID, [String])
    }

    private let publicSponsorships: SponsorshipCreditsResponse?
    private let availability: SponsorshipAvailabilityResponse?
    private let advertiserSponsorships: [AdvertiserSponsorship]
    private let advertiserPurchases: [PurchaseHistoryItem]
    private let claimResult: PurchaseResult?
    private let lookupResult: PurchaseLookupResponse?
    private let lookupResultsBySignedTransactionInfo: [String: PurchaseLookupResponse]
    private let entitlement: SponsorshipEntitlementResponse?
    private let failure: AppError?
    private let availabilityFailure: AppError?
    private let availabilityProvider: (@Sendable (Festival.ID) async throws -> SponsorshipAvailabilityResponse)?
    private let advertiserSponsorshipsFailure: AppError?
    private let claimFailure: AppError?
    private let lookupFailure: AppError?
    private let entitlementFailure: AppError?
    private(set) var recorded: [Call] = []

    init(
        publicSponsorships: SponsorshipCreditsResponse? = nil,
        availability: SponsorshipAvailabilityResponse? = nil,
        advertiserSponsorships: [AdvertiserSponsorship] = [],
        advertiserPurchases: [PurchaseHistoryItem] = [],
        claimResult: PurchaseResult? = nil,
        lookupResult: PurchaseLookupResponse? = nil,
        lookupResultsBySignedTransactionInfo: [String: PurchaseLookupResponse] = [:],
        entitlement: SponsorshipEntitlementResponse? = nil,
        failure: AppError? = nil,
        availabilityFailure: AppError? = nil,
        availabilityProvider: (@Sendable (Festival.ID) async throws -> SponsorshipAvailabilityResponse)? = nil,
        advertiserSponsorshipsFailure: AppError? = nil,
        claimFailure: AppError? = nil,
        lookupFailure: AppError? = nil,
        entitlementFailure: AppError? = nil
    ) {
        self.publicSponsorships = publicSponsorships
        self.availability = availability
        self.advertiserSponsorships = advertiserSponsorships
        self.advertiserPurchases = advertiserPurchases
        self.claimResult = claimResult
        self.lookupResult = lookupResult
        self.lookupResultsBySignedTransactionInfo = lookupResultsBySignedTransactionInfo
        self.entitlement = entitlement
        self.failure = failure
        self.availabilityFailure = availabilityFailure
        self.availabilityProvider = availabilityProvider
        self.advertiserSponsorshipsFailure = advertiserSponsorshipsFailure
        self.claimFailure = claimFailure
        self.lookupFailure = lookupFailure
        self.entitlementFailure = entitlementFailure
    }

    func calls() -> [Call] { recorded }

    func fetchPublicSponsorships(festivalId: Festival.ID) async throws -> SponsorshipCreditsResponse {
        recorded.append(.publicSponsorships(festivalId))
        if let failure { throw failure }
        guard let publicSponsorships else { throw SpyInvocationError.unexpected("public sponsorships") }
        return publicSponsorships
    }

    func fetchAvailability(festivalId: Festival.ID) async throws -> SponsorshipAvailabilityResponse {
        recorded.append(.availability(festivalId))
        if let failure = availabilityFailure ?? failure { throw failure }
        if let availabilityProvider { return try await availabilityProvider(festivalId) }
        guard let availability else { throw SpyInvocationError.unexpected("availability") }
        return availability
    }

    func fetchAdvertiserSponsorships() async throws -> [AdvertiserSponsorship] {
        recorded.append(.advertiserSponsorships)
        if let failure = advertiserSponsorshipsFailure ?? failure { throw failure }
        return advertiserSponsorships
    }

    func fetchAdvertiserPurchases() async throws -> [PurchaseHistoryItem] {
        recorded.append(.advertiserPurchases)
        if let failure { throw failure }
        return advertiserPurchases
    }

    func claim(festivalId: Festival.ID, signedTransactionInfo: String, name: String) async throws -> PurchaseResult {
        recorded.append(.claim(festivalId, signedTransactionInfo, name))
        if let failure = claimFailure ?? failure { throw failure }
        guard let claimResult else { throw SpyInvocationError.unexpected("claim") }
        return claimResult
    }

    func lookup(signedTransactionInfo: String) async throws -> PurchaseLookupResponse {
        recorded.append(.lookup(signedTransactionInfo))
        if let failure = lookupFailure ?? failure { throw failure }
        guard let lookupResult = lookupResultsBySignedTransactionInfo[signedTransactionInfo] ?? self.lookupResult else {
            throw SpyInvocationError.unexpected("lookup")
        }
        return lookupResult
    }

    func fetchEntitlement(
        festivalId: Festival.ID,
        signedTransactionInfos: [String]
    ) async throws -> SponsorshipEntitlementResponse {
        recorded.append(.entitlement(festivalId, signedTransactionInfos))
        if let failure = entitlementFailure ?? failure { throw failure }
        guard let entitlement else { throw SpyInvocationError.unexpected("entitlement") }
        return entitlement
    }
}

actor SponsorshipUsecaseSpy: SponsorshipUsecaseProtocol {
    enum Call: Equatable, Sendable {
        case loadProducts
        case purchase(Festival.ID, SponsorshipProductID, String, UserRole)
        case recover(String, Festival.ID, String, UserRole)
        case restore(UserRole)
    }

    private let entitlementResponse: SponsorshipEntitlementResponse
    private(set) var productLoadCount = 0
    private(set) var entitlementFestivalIDs: [Festival.ID] = []
    private(set) var publicSponsorshipLoads: [Festival.ID] = []
    private let publicSponsorships: SponsorshipCreditsResponse?
    private let publicSponsorshipsFailure: AppError?
    private let publicSponsorshipsProvider: (@Sendable (Festival.ID) async throws -> SponsorshipCreditsResponse)?
    private let products: [SponsorshipProduct]
    private let purchaseOutcome: SponsorshipPurchaseOutcome?
    private let recoveryOutcome: SponsorshipPurchaseOutcome?
    private let restoreOutcome: SponsorshipRestoreOutcome?
    private(set) var recorded: [Call] = []
    private var caches: [Festival.ID: SponsorshipCreditsResponse] = [:]

    init(
        entitlementResponse: SponsorshipEntitlementResponse = .init(editionId: "edition", plan: nil),
        publicSponsorships: SponsorshipCreditsResponse? = nil,
        publicSponsorshipsFailure: AppError? = nil,
        publicSponsorshipsProvider: (@Sendable (Festival.ID) async throws -> SponsorshipCreditsResponse)? = nil,
        products: [SponsorshipProduct] = [],
        purchaseOutcome: SponsorshipPurchaseOutcome? = nil,
        recoveryOutcome: SponsorshipPurchaseOutcome? = nil,
        restoreOutcome: SponsorshipRestoreOutcome? = nil,
        caches: [Festival.ID: SponsorshipCreditsResponse] = [:]
    ) {
        self.entitlementResponse = entitlementResponse
        self.publicSponsorships = publicSponsorships
        self.publicSponsorshipsFailure = publicSponsorshipsFailure
        self.publicSponsorshipsProvider = publicSponsorshipsProvider
        self.products = products
        self.purchaseOutcome = purchaseOutcome
        self.recoveryOutcome = recoveryOutcome
        self.restoreOutcome = restoreOutcome
        self.caches = caches
    }

    func loadProducts() async throws -> [SponsorshipProduct] {
        productLoadCount += 1
        recorded.append(.loadProducts)
        return products
    }
    func fetchCurrentEntitlement(festivalId: Festival.ID) async throws -> SponsorshipEntitlementResponse {
        entitlementFestivalIDs.append(festivalId)
        return entitlementResponse
    }
    func loadPublicSponsorships(festivalId: Festival.ID) async throws -> SponsorshipCreditsResponse {
        publicSponsorshipLoads.append(festivalId)
        if let publicSponsorshipsFailure { throw publicSponsorshipsFailure }
        if let publicSponsorshipsProvider { return try await publicSponsorshipsProvider(festivalId) }
        return publicSponsorships
            ?? SponsorshipCreditsResponse(
                festivalId: festivalId,
                editionId: "edition",
                credits: []
            )
    }
    func loadPublicSponsorshipsCache(festivalId: Festival.ID) async throws -> SponsorshipCreditsResponse? {
        caches[festivalId]
    }
    func savePublicSponsorshipsCache(_ response: SponsorshipCreditsResponse) async throws {
        caches[response.festivalId] = response
    }
    func deletePublicSponsorshipsCache(festivalId: Festival.ID, editionId: Edition.ID) async {
        if caches[festivalId]?.editionId == editionId {
            caches[festivalId] = nil
        }
    }
    func loadAdvertiserSponsorships() async throws -> [AdvertiserSponsorship] {
        throw SpyInvocationError.unexpected("loadAdvertiserSponsorships")
    }
    func loadAdvertiserPurchases() async throws -> [PurchaseHistoryItem] {
        throw SpyInvocationError.unexpected("loadAdvertiserPurchases")
    }
    func purchase(festivalId: Festival.ID, productId: SponsorshipProductID, name: String, userRole: UserRole)
        async throws -> SponsorshipPurchaseOutcome
    {
        recorded.append(.purchase(festivalId, productId, name, userRole))
        guard let purchaseOutcome else { throw SpyInvocationError.unexpected("purchase") }
        return purchaseOutcome
    }
    func recoverPurchase(transactionId: String, festivalId: Festival.ID, name: String, userRole: UserRole) async throws
        -> SponsorshipPurchaseOutcome
    {
        recorded.append(.recover(transactionId, festivalId, name, userRole))
        guard let recoveryOutcome else { throw SpyInvocationError.unexpected("recoverPurchase") }
        return recoveryOutcome
    }
    func resolveUnlinkedPurchaseDraft(
        festivalId: Festival.ID,
        productId: SponsorshipProductID,
        name: String,
        userRole: UserRole
    ) async throws -> SponsorshipPurchaseDraftResolutionOutcome {
        throw SpyInvocationError.unexpected("resolveUnlinkedPurchaseDraft")
    }
    func restorePurchases(userRole: UserRole) async throws -> SponsorshipRestoreOutcome {
        recorded.append(.restore(userRole))
        guard let restoreOutcome else { throw SpyInvocationError.unexpected("restorePurchases") }
        return restoreOutcome
    }
    func loadPurchaseDrafts() async -> [SponsorshipPurchaseDraft] { [] }
    func calls() -> [Call] { recorded }
}

actor SponsorshipCreditsResponseGate {
    private var pending: [Festival.ID: CheckedContinuation<SponsorshipCreditsResponse, Never>] = [:]
    private var startWaiters: [Festival.ID: [CheckedContinuation<Void, Never>]] = [:]

    func response(for festivalId: Festival.ID) async -> SponsorshipCreditsResponse {
        await withCheckedContinuation { continuation in
            pending[festivalId] = continuation
            startWaiters.removeValue(forKey: festivalId)?.forEach { $0.resume() }
        }
    }

    func waitUntilRequested(_ festivalId: Festival.ID) async {
        guard pending[festivalId] == nil else { return }
        await withCheckedContinuation { continuation in
            startWaiters[festivalId, default: []].append(continuation)
        }
    }

    func resolve(_ response: SponsorshipCreditsResponse, for festivalId: Festival.ID) {
        pending.removeValue(forKey: festivalId)?.resume(returning: response)
    }
}
