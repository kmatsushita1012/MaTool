import Shared
import Testing
@testable import Backend

struct DistrictRoleTest {
    @Test
    func districtRoleOrGuest_参加状態と照合結果を反映する() {
        let active = District.mock(id: "district-1", festivalId: "festival-1")
        var inactive = active
        inactive.isActive = false

        #expect(districtRoleOrGuest(.district(active.id), district: active) == .district(active.id))
        #expect(districtRoleOrGuest(.district(inactive.id), district: inactive) == .guest)
        #expect(districtRoleOrGuest(.district(active.id), district: nil) == .guest)
        #expect(
            districtRoleOrGuest(.district(active.id), district: .mock(id: "district-2", festivalId: "festival-1"))
                == .district(active.id))
        #expect(districtRoleOrGuest(.headquarter("festival-1"), district: inactive) == .headquarter("festival-1"))
        #expect(districtRoleOrGuest(.advertiser("owner-1"), district: nil) == .advertiser("owner-1"))
        #expect(districtRoleOrGuest(.guest, district: active) == .guest)
    }
}
