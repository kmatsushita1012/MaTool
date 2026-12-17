@testable import iOSApp
import Shared

struct FailingFestivalInfoDistrictSpy: FetchDistrictUseCaseProtocol {
    let error: AppError

    func callAsFunction(districtId: District.ID) async throws -> DistrictPack {
        throw error
    }

    func fetchAll(festivalId: Festival.ID) async throws -> [District] {
        throw error
    }
}
