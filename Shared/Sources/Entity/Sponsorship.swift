import Foundation

public enum SponsorshipPlan: String, Entity {
    case silver
    case gold
    case platinum
}

public struct Sponsorship: Entity, Identifiable {
    public let id: String
    public let editionId: Edition.ID
    @NullEncodable public var storeId: Store.ID?
    public let name: String
    public let plan: SponsorshipPlan
    public let grantedAt: Date
    @NullEncodable public var revokedAt: Date?
    public var sourceTransactionIds: Set<String>

    public init(
        id: String,
        editionId: Edition.ID,
        storeId: Store.ID? = nil,
        name: String,
        plan: SponsorshipPlan,
        grantedAt: Date,
        revokedAt: Date? = nil,
        sourceTransactionIds: Set<String> = []
    ) {
        self.id = id
        self.editionId = editionId
        self.storeId = storeId
        self.name = name
        self.plan = plan
        self.grantedAt = grantedAt
        self.revokedAt = revokedAt
        self.sourceTransactionIds = sourceTransactionIds
    }
}
