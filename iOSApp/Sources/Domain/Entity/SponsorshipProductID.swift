import Foundation

enum SponsorshipProductID: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case silverSingle = "sponsorship.silver.single"
    case silverAnnual = "sponsorship.silver.annual"
    case goldSingle = "sponsorship.gold.single"
    case goldAnnual = "sponsorship.gold.annual"
    case platinumSingle = "sponsorship.platinum.single"
    case platinumAnnual = "sponsorship.platinum.annual"
}
