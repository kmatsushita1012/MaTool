import Dependencies
import Shared

enum SponsorshipRepositoryKey: DependencyKey {
    static let liveValue: any SponsorshipRepositoryProtocol = SponsorshipRepository()
}

extension DependencyValues {
    var sponsorshipRepository: any SponsorshipRepositoryProtocol {
        get { self[SponsorshipRepositoryKey.self] }
        set { self[SponsorshipRepositoryKey.self] = newValue }
    }
}

protocol SponsorshipRepositoryProtocol: Sendable {
    func query(editionId: Edition.ID) async throws -> [Sponsorship]
    func query(ownerId: String) async throws -> [Sponsorship]
    func query(sourceTransactionId: String) async throws -> [Sponsorship]
    func put(_ sponsorship: Sponsorship) async throws
}

struct SponsorshipRepository: SponsorshipRepositoryProtocol {
    private let store: DataStore

    init() {
        @Dependency(\.dataStoreFactory) var storeFactory
        store = storeFactory()
    }

    func query(editionId: Edition.ID) async throws -> [Sponsorship] {
        try await store.query(
            indexName: nil,
            keyConditions: [.equals("pk", "EDITION#\(editionId)"), .beginsWith("sk", "SPONSORSHIP#")],
            filterConditions: [],
            limit: nil,
            ascending: true,
            consistentRead: true,
            as: SponsorshipRecord.self
        ).map(\.content)
    }

    func query(ownerId: String) async throws -> [Sponsorship] {
        try await store.query(
            indexName: nil,
            keyConditions: [.equals("pk", "USER#\(ownerId)"), .beginsWith("sk", "SPONSORSHIP#")],
            filterConditions: [],
            limit: nil,
            ascending: true,
            consistentRead: true,
            as: SponsorshipOwnerRecord.self
        ).map(\.content)
    }

    func query(sourceTransactionId: String) async throws -> [Sponsorship] {
        try await store.query(
            indexName: nil,
            keyConditions: [
                .equals("pk", "PURCHASESOURCE#\(sourceTransactionId)"),
                .beginsWith("sk", "SPONSORSHIP#"),
            ],
            filterConditions: [],
            limit: nil,
            ascending: true,
            consistentRead: true,
            as: SponsorshipSourceRecord.self
        ).map(\.content)
    }

    func put(_ sponsorship: Sponsorship) async throws {
        try await store.put(SponsorshipRecord(sponsorship))
        if let ownerId = sponsorship.ownerId {
            try await store.put(SponsorshipOwnerRecord(ownerId: ownerId, sponsorship: sponsorship))
        }
        for sourceTransactionId in sponsorship.sourceTransactionIds.sorted() {
            try await store.put(
                SponsorshipSourceRecord(
                    transactionId: sourceTransactionId,
                    sponsorship: sponsorship
                ))
        }
    }
}

/// Derived reference index that lets refund processing find qualifications in
/// every edition rooted in a transaction, including years without a PurchaseRecord.
struct SponsorshipSourceRecord: RecordProtocol {
    typealias Content = Sponsorship
    let pk: String
    let sk: String
    let type: String
    let id: String
    let content: Sponsorship

    init(transactionId: String, sponsorship: Sponsorship) {
        pk = "PURCHASESOURCE#\(transactionId)"
        sk = "SPONSORSHIP#\(sponsorship.editionId)#\(sponsorship.id)"
        type = "SPONSORSHIPSOURCEREFERENCE"
        id = "\(transactionId)#\(sponsorship.editionId)#\(sponsorship.id)"
        content = sponsorship
    }
}

private typealias SponsorshipRecord = Record<Sponsorship>

private struct SponsorshipOwnerRecord: RecordProtocol {
    typealias Content = Sponsorship
    let pk: String
    let sk: String
    let type: String
    let id: String
    let content: Sponsorship

    init(ownerId: String, sponsorship: Sponsorship) {
        pk = "USER#\(ownerId)"
        sk = "SPONSORSHIP#\(sponsorship.editionId)"
        type = "SPONSORSHIPOWNERREFERENCE"
        id = "\(ownerId)#\(sponsorship.editionId)#\(sponsorship.id)"
        content = sponsorship
    }
}

private extension Record where Content == Sponsorship {
    init(_ sponsorship: Sponsorship) {
        self.init(
            pk: "EDITION#\(sponsorship.editionId)",
            sk: "SPONSORSHIP#\(sponsorship.id)",
            content: sponsorship
        )
    }
}
