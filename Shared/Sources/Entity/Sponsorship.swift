import Foundation

public enum SponsorshipPlan: String, Entity {
    case silver
    case gold
    case platinum
}

public struct Sponsorship: Entity, Identifiable {
    /// Stable opaque identifier. It must not expose an owner ID or Apple transaction ID.
    public let id: String
    public let editionId: Edition.ID
    @NullEncodable public var ownerId: String?
    public let name: String
    public let plan: SponsorshipPlan
    public let grantedAt: Date
    @NullEncodable public var revokedAt: Date?
    public var sourceTransactionIds: Set<String>

    public init(
        id: String,
        editionId: Edition.ID,
        ownerId: String? = nil,
        name: String,
        plan: SponsorshipPlan,
        grantedAt: Date,
        revokedAt: Date? = nil,
        sourceTransactionIds: Set<String> = []
    ) {
        self.id = id
        self.editionId = editionId
        self.ownerId = ownerId
        self.name = name
        self.plan = plan
        self.grantedAt = grantedAt
        self.revokedAt = revokedAt
        self.sourceTransactionIds = sourceTransactionIds
    }
}
