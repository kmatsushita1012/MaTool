import Foundation
import Shared
import Testing

struct AdvertisementTests {
    @Test("広告配置は既存のbanner/interstitialを維持する")
    func adPlacementsRoundTrip() throws {
        #expect(try JSONDecoder().decode(StoreAdPlacement.self, from: #""banner""#.data(using: .utf8)!) == .banner)
        #expect(
            try JSONDecoder().decode(StoreAdPlacement.self, from: #""interstitial""#.data(using: .utf8)!)
                == .interstitial)
        #expect(StoreAdPlacement.banner.creditCost == 1)
        #expect(StoreAdPlacement.interstitial.creditCost == 2)
    }
}
