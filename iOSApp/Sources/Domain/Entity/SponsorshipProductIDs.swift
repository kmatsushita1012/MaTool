import Foundation

struct SponsorshipProductIDs: Equatable, Sendable {
    let silverSingle: String
    let silverAnnual: String
    let goldSingle: String
    let goldAnnual: String
    let platinumSingle: String
    let platinumAnnual: String

    var all: [String] {
        [silverSingle, silverAnnual, goldSingle, goldAnnual, platinumSingle, platinumAnnual]
    }
}
