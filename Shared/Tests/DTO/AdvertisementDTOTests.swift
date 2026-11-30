import Foundation
import Shared
import Testing

struct AdvertisementDTOTests {
    @Test("公開 Store DTO は停止中の画像を null にし内部情報を返さない")
    func publicStoreHidesImagesAndPrivateFields() throws {
        let store = Store(
            id: "store-1",
            festivalId: "festival-1",
            ownerId: "private-owner",
            purchaseAccountToken: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "Store",
            address: "Address",
            coordinate: Coordinate(latitude: 35, longitude: 139),
            businessHours: "",
            bannerImagePath: "https://cdn.example/banner.jpg"
        )
        let dto = PublicStore(store: store, hideImages: true)
        let data = try JSONEncoder().encode(dto)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(object["bannerImagePath"] is NSNull)
        #expect(object["ownerId"] == nil)
        #expect(object["purchaseAccountToken"] == nil)
    }

    @Test("AdCandidate は配信対象のEditionを保持し、旧呼び出し元もdecodeできる")
    func adCandidateRoundTripsEdition() throws {
        let candidate = AdCandidate(
            storeId: "store-1",
            festivalId: "festival-1",
            editionId: "edition-2027",
            placement: .banner,
            imagePath: "https://cdn.example/banner.jpg",
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            impressionId: "impression-1",
            impressionToken: "token"
        )

        let data = try JSONEncoder().encode(candidate)
        #expect(try JSONDecoder().decode(AdCandidate.self, from: data) == candidate)
        #expect(AdCandidate(
            storeId: "store-1",
            festivalId: "festival-1",
            placement: .banner,
            imagePath: "image",
            updatedAt: .now,
            impressionId: "impression-1",
            impressionToken: "token"
        ).editionId == nil)

        var legacyObject = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacyObject.removeValue(forKey: "editionId")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyObject)
        #expect(try JSONDecoder().decode(AdCandidate.self, from: legacyData).editionId == nil)
    }

    @Test("広告とImpressionの報告DTOをCodableで往復できる")
    func advertisementReportRequestsRoundTrip() throws {
        let impression = ImpressionReportRequest(impressionId: "impression-1", impressionToken: "token")
        #expect(try JSONDecoder().decode(ImpressionReportRequest.self, from: JSONEncoder().encode(impression)) == impression)

        let report = AdvertisementReportRequest(storeId: "store-1", placement: .interstitial, reason: "image issue")
        #expect(try JSONDecoder().decode(AdvertisementReportRequest.self, from: JSONEncoder().encode(report)) == report)

        let reportWithoutPlacement = AdvertisementReportRequest(storeId: "store-2", reason: "other")
        #expect(try JSONDecoder().decode(
            AdvertisementReportRequest.self,
            from: JSONEncoder().encode(reportWithoutPlacement)
        ) == reportWithoutPlacement)
    }
}
