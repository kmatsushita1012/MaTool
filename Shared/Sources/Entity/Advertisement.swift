import Foundation

public enum StoreAdPlacement: String, Entity {
    case banner
    case interstitial

    // Legacy Credit advertising cost remains until advertisement eligibility migrates to Sponsorship.
    public var creditCost: Int {
        switch self {
        case .banner: 1
        case .interstitial: 2
        }
    }
}
