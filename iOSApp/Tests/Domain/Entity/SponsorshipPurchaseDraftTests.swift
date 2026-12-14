import Foundation
import Testing
@testable import iOSApp

struct SponsorshipPurchaseDraftTests {
    @Test("購入draftは祭典・商品・掲載名・所有者・Token・任意取引IDを保存して復元できる")
    func roundTripsPurchaseDraft() throws {
        let draft = SponsorshipPurchaseDraft(
            festivalId: "festival", productId: .silverAnnual, name: "Sponsor",
            ownerId: nil, appAccountToken: UUID(uuidString: "00000000-0000-0000-0000-000000000051")!,
            transactionId: "transaction"
        )

        let encoded = try JSONEncoder().encode(draft)
        let decoded = try JSONDecoder().decode(SponsorshipPurchaseDraft.self, from: encoded)

        #expect(decoded == draft)
        #expect(decoded.festivalId == "festival")
        #expect(decoded.productId == .silverAnnual)
        #expect(decoded.ownerId == nil)
        #expect(decoded.transactionId == "transaction")
    }
}
