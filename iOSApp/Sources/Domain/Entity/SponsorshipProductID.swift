import Foundation
import Shared

enum SponsorshipProductID: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case silverSingle = "sponsorship.silver.single"
    case silverAnnual = "sponsorship.silver.annual"
    case goldSingle = "sponsorship.gold.single"
    case goldAnnual = "sponsorship.gold.annual"
    case platinumSingle = "sponsorship.platinum.single"
    case platinumAnnual = "sponsorship.platinum.annual"

    var plan: SponsorshipPlan {
        switch self {
        case .silverSingle, .silverAnnual: .silver
        case .goldSingle, .goldAnnual: .gold
        case .platinumSingle, .platinumAnnual: .platinum
        }
    }

    var purchaseMode: SponsorshipPurchaseMode {
        switch self {
        case .silverSingle, .goldSingle, .platinumSingle: .single
        case .silverAnnual, .goldAnnual, .platinumAnnual: .annual
        }
    }

    var annualProductID: Self {
        switch self {
        case .silverSingle, .silverAnnual: .silverAnnual
        case .goldSingle, .goldAnnual: .goldAnnual
        case .platinumSingle, .platinumAnnual: .platinumAnnual
        }
    }
}
