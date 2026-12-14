import Foundation
import Shared

struct SponsorshipPurchaseDraft: Codable, Equatable, Sendable {
    let festivalId: Festival.ID
    let productId: SponsorshipProductID
    let name: String
    let ownerId: String?
    let appAccountToken: UUID
    var transactionId: String?
}

enum SponsorshipPurchaseMode: String, Codable, Equatable, Sendable {
    case single
    case annual
}
