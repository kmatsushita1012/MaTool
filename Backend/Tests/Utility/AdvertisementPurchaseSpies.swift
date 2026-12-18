import Foundation
import Shared
@testable import Backend

actor StoreRepositorySpy: StoreRepositoryProtocol {
    private var storedStores: [Store]
    private(set) var getOwnedCallCount = 0

    init(store: Store? = nil, stores: [Store] = []) {
        storedStores = (store.map { [$0] } ?? []) + stores
    }

    func get(id: Store.ID, festivalId: Festival.ID, consistentRead: Bool) async throws -> Store? {
        storedStores.first { $0.id == id && $0.festivalId == festivalId }
    }

    func find(id: Store.ID) async throws -> Store? {
        storedStores.first { $0.id == id }
    }

    func getOwned(id: Store.ID, ownerId: String) async throws -> Store? {
        getOwnedCallCount += 1
        return storedStores.first { $0.id == id && $0.ownerId == ownerId }
    }

    func storesOwned(by ownerId: String) async throws -> [Store] {
        storedStores.filter { $0.ownerId == ownerId }
    }

    func stores(in festivalId: Festival.ID) async throws -> [Store] {
        storedStores.filter { $0.festivalId == festivalId }
    }

    func create(_ store: Store) async throws {
        storedStores.append(store)
    }

    func update(_ store: Store) async throws -> Store {
        if let index = storedStores.firstIndex(where: { $0.id == store.id }) {
            storedStores[index] = store
        }
        return store
    }

    func snapshot() -> Store? {
        storedStores.first
    }

    func snapshot(id: Store.ID) -> Store? {
        storedStores.first { $0.id == id }
    }
}

actor CreditRepositorySpy: CreditRepositoryProtocol {
    private var account: CreditAccount?

    init(account: CreditAccount? = nil) {
        self.account = account
    }

    func get(storeId: Store.ID) async throws -> CreditAccount? {
        account?.storeId == storeId ? account : nil
    }

    func set(_ account: CreditAccount) {
        self.account = account
    }
}

actor PurchaseRepositorySpy: PurchaseRepositoryProtocol {
    private var records: [String: PurchaseRecord] = [:]
    private var seriesSnapshots: [[PurchaseRecord]] = []
    private(set) var grantCalls: [PurchaseRecord] = []
    private(set) var refundMarkerCalls: [PurchaseRecord] = []
    private(set) var notificationCalls: [PurchaseRecord] = []
    private var grantResult = true
    private var sponsorshipPurchaseResult = true
    private(set) var sponsorshipPurchaseCalls: [PurchaseRecord] = []
    private(set) var savedSponsorships: [Sponsorship] = []
    private(set) var sponsorshipNotificationCalls: [PurchaseRecord] = []
    private(set) var sponsorshipNotificationSponsorshipUpdates: [Sponsorship] = []
    private var advertiserHistoryItems: [PurchaseHistoryItem] = []
    private var advertiserHistoryByOwner: [String: [PurchaseHistoryItem]] = [:]
    private(set) var advertiserHistoryOwners: [String] = []

    init(
        records: [PurchaseRecord] = [],
        grantResult: Bool = true,
        advertiserHistoryItems: [PurchaseHistoryItem] = [],
        advertiserHistoryByOwner: [String: [PurchaseHistoryItem]] = [:],
        seriesSnapshots: [[PurchaseRecord]] = []
    ) {
        self.records = Dictionary(uniqueKeysWithValues: records.map { ($0.transactionId, $0) })
        self.grantResult = grantResult
        self.advertiserHistoryItems = advertiserHistoryItems
        self.advertiserHistoryByOwner = advertiserHistoryByOwner
        self.seriesSnapshots = seriesSnapshots
    }

    func get(transactionId: String) async throws -> PurchaseRecord? {
        records[transactionId]
    }

    func series(originalTransactionId: String) async throws -> [PurchaseRecord] {
        if !seriesSnapshots.isEmpty { return seriesSnapshots.removeFirst() }
        return records.values.filter { $0.originalTransactionId == originalTransactionId }
    }

    func advertiserHistory(ownerId: String) async throws -> [PurchaseHistoryItem] {
        advertiserHistoryOwners.append(ownerId)
        return advertiserHistoryByOwner[ownerId] ?? advertiserHistoryItems
    }

    func history(storeId: Store.ID) async throws -> [PurchaseHistoryItem] { [] }

    func saveSponsorshipPurchase(
        _ record: PurchaseRecord,
        replacing oldRecord: PurchaseRecord?,
        sponsorship: Sponsorship,
        replacingSponsorship: Sponsorship?,
        history: PurchaseHistoryItem,
        bindsTransactionSeries: Bool
    ) async throws -> Bool {
        sponsorshipPurchaseCalls.append(record)
        guard sponsorshipPurchaseResult, records[record.transactionId] == oldRecord else { return false }
        records[record.transactionId] = record
        savedSponsorships.append(sponsorship)
        if record.ownerId != nil { advertiserHistoryItems.append(history) }
        return true
    }

    func saveSponsorshipNotification(
        _ record: PurchaseRecord,
        replacing oldRecord: PurchaseRecord?,
        expectedPurchaseSources: [PurchaseRecord],
        expectedSponsorships: [Sponsorship],
        sponsorships: [Sponsorship]
    ) async throws -> Bool {
        sponsorshipNotificationCalls.append(record)
        guard records[record.transactionId] == oldRecord,
            expectedPurchaseSources.allSatisfy({ records[$0.transactionId] == $0 })
        else { return false }
        records[record.transactionId] = record
        sponsorshipNotificationSponsorshipUpdates.append(contentsOf: sponsorships)
        savedSponsorships = sponsorships + savedSponsorships
        return true
    }

    func grant(
        _ record: PurchaseRecord, replacing oldRecord: PurchaseRecord?, credit: CreditAccount, newBalance: Int,
        newLastPurchasedAt: Date
    ) async throws -> Bool {
        grantCalls.append(record)
        if grantResult { records[record.transactionId] = record }
        return grantResult
    }

    func createRefundMarker(_ record: PurchaseRecord) async throws -> Bool {
        refundMarkerCalls.append(record)
        records[record.transactionId] = record
        return true
    }

    func applyNotification(
        _ record: PurchaseRecord, replacing oldRecord: PurchaseRecord, credit: CreditAccount?, newBalance: Int?
    ) async throws -> Bool {
        notificationCalls.append(record)
        records[record.transactionId] = record
        return true
    }

    func set(_ record: PurchaseRecord) {
        records[record.transactionId] = record
    }

    func setSponsorshipPurchaseResult(_ value: Bool) {
        sponsorshipPurchaseResult = value
    }

    func sponsorshipSnapshot() -> [Sponsorship] { savedSponsorships }
}

actor SponsorshipRepositorySpy: SponsorshipRepositoryProtocol {
    private var values: [Sponsorship]
    private(set) var putCalls: [Sponsorship] = []

    init(sponsorships: [Sponsorship] = []) { values = sponsorships }

    func query(editionId: Edition.ID) async throws -> [Sponsorship] {
        values.filter { $0.editionId == editionId }
    }

    func query(ownerId: String) async throws -> [Sponsorship] {
        values.filter { $0.ownerId == ownerId }
    }

    func query(sourceTransactionId: String) async throws -> [Sponsorship] {
        values.filter { $0.sourceTransactionIds.contains(sourceTransactionId) }
    }

    func put(_ sponsorship: Sponsorship) async throws {
        putCalls.append(sponsorship)
        values.removeAll { $0.id == sponsorship.id && $0.editionId == sponsorship.editionId }
        values.append(sponsorship)
    }
}

actor AppStoreClientSpy: AppStoreClientProtocol {
    private let purchase: VerifiedPurchase
    private var current: VerifiedPurchase
    private var currentPurchases: [String: VerifiedPurchase]
    private var activeSubscriptionPurchases: [String: [VerifiedPurchase]]
    private var notification: VerifiedPurchaseNotification
    private var purchaseVerificationFailure = false
    private var currentPurchaseFailure = false
    private var activeSubscriptionFailure = false
    private(set) var currentPurchaseCallCount = 0
    private(set) var activeSubscriptionCallCount = 0
    private(set) var activeSubscriptionRequestedSeries: [String] = []
    private(set) var notificationVerificationCallCount = 0

    init(
        purchase: VerifiedPurchase,
        current: VerifiedPurchase? = nil,
        currentPurchases: [String: VerifiedPurchase] = [:],
        activeSubscriptionPurchases: [String: [VerifiedPurchase]] = [:],
        notification: VerifiedPurchaseNotification
    ) {
        self.purchase = purchase
        self.current = current ?? purchase
        self.currentPurchases = currentPurchases
        self.activeSubscriptionPurchases = activeSubscriptionPurchases
        self.notification = notification
    }

    func verifyPurchase(signedTransactionInfo: String) async throws -> VerifiedPurchase {
        if purchaseVerificationFailure {
            throw Error.badRequest("Apple の購入署名を検証できませんでした。")
        }
        return purchase
    }

    func currentPurchase(transactionId: String, environment: String) async throws -> VerifiedPurchase {
        currentPurchaseCallCount += 1
        if currentPurchaseFailure { throw TestError.intentional }
        return currentPurchases[transactionId] ?? current
    }

    func activeSubscriptions(originalTransactionId: String, environment: String) async throws -> [VerifiedPurchase] {
        activeSubscriptionCallCount += 1
        activeSubscriptionRequestedSeries.append(originalTransactionId)
        if activeSubscriptionFailure { throw TestError.intentional }
        return activeSubscriptionPurchases[originalTransactionId] ?? [currentPurchases.values.first ?? current]
    }

    func verifyNotification(signedPayload: String) async throws -> VerifiedPurchaseNotification {
        notificationVerificationCallCount += 1
        return notification
    }

    func setNotification(_ notification: VerifiedPurchaseNotification) {
        self.notification = notification
    }

    func setPurchaseVerificationFailure() {
        purchaseVerificationFailure = true
    }

    func setCurrentPurchaseFailure(_ value: Bool = true) {
        currentPurchaseFailure = value
    }

    func setActiveSubscriptionFailure(_ value: Bool = true) {
        activeSubscriptionFailure = value
    }

    func setActiveSubscriptions(_ purchases: [VerifiedPurchase], for originalTransactionId: String) {
        activeSubscriptionPurchases[originalTransactionId] = purchases
    }

    func setCurrentPurchase(_ purchase: VerifiedPurchase) {
        current = purchase
        currentPurchases.removeAll()
    }
}

actor AppStoreNotificationHistoryClientSpy: AppStoreNotificationHistoryClientProtocol {
    private let payloads: [String]
    private(set) var requestedRange: (Date, Date)?

    init(payloads: [String]) {
        self.payloads = payloads
    }

    func failedNotifications(startDate: Date, endDate: Date) async throws -> [String] {
        requestedRange = (startDate, endDate)
        return payloads
    }
}
