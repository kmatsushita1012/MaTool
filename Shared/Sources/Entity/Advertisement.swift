import Foundation

public enum StoreAdPlacement: String, Entity {
    case banner
    case interstitial

    // Legacy Credit advertising cost remains until advertisement eligibility migrates to Sponsorship.
    @available(*, deprecated, message: "旧Credit広告費用です。協賛移行後に削除します。")
    public var creditCost: Int {
        switch self {
        case .banner: 1
        case .interstitial: 2
        }
    }
}
