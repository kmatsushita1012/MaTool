import Shared

func districtRoleOrGuest(_ user: UserRole, district: District?) -> UserRole {
    guard case let .district(userDistrictId) = user else { return user }
    guard let district else { return .guest }
    guard district.id == userDistrictId else { return user }
    guard district.isActive else { return .guest }
    return user
}
