import Foundation
import Shared
import Testing

struct DistrictTests {
    @Test
    func newDistrictDefaultsToActive() {
        #expect(makeDistrict().isActive)
    }

    @Test
    func missingIsActiveKeyDecodesAsActive() throws {
        let district = makeDistrict()
        let encoded = try JSONEncoder().encode(district)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "isActive")
        let legacyData = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(District.self, from: legacyData)
        let reencoded = try JSONEncoder().encode(decoded)
        let reencodedObject = try #require(JSONSerialization.jsonObject(with: reencoded) as? [String: Any])

        #expect(decoded.isActive)
        #expect(reencodedObject["isActive"] as? Bool == true)
    }

    @Test
    func falseIsActiveAndNullableFieldsRoundTrip() throws {
        var district = makeDistrict()
        district.isActive = false

        let data = try JSONEncoder().encode(district)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let decoded = try JSONDecoder().decode(District.self, from: data)

        #expect(object["isActive"] as? Bool == false)
        #expect(object["subname"] is NSNull)
        #expect(object["group"] is NSNull)
        #expect(object["description"] is NSNull)
        #expect(object["base"] is NSNull)
        #expect(decoded == district)
    }

    @Test
    func invalidIsActiveTypeFailsToDecode() throws {
        let encoded = try JSONEncoder().encode(makeDistrict())
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])

        for value in ["false" as Any, NSNull()] {
            object["isActive"] = value
            let data = try JSONSerialization.data(withJSONObject: object)

            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(District.self, from: data)
            }
        }
    }

    private func makeDistrict() -> District {
        District(id: "district-1", name: "District", festivalId: "festival-1")
    }
}
