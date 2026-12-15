@testable import iOSApp
import Shared

struct SupersedingFestivalFetcherSpy: SceneDataFetcherProtocol {
    let response: LaunchFestivalPack
    let sessionCoordinator: SceneSessionCoordinatorSpy

    func launchFestival(festivalId: Festival.ID) async throws -> LaunchFestivalPack {
        _ = await sessionCoordinator.beginSession()
        return response
    }

    func launchFestival(districtId: District.ID) async throws -> LaunchFestivalPack {
        throw CancellationError()
    }

    func launchDistrict(districtId: District.ID, periodId: Period.ID?) async throws -> LaunchDistrictPack {
        throw CancellationError()
    }
}
