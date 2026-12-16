import Foundation
import ComposableArchitecture
import Dependencies
import Shared

protocol SaveDistrictUseCaseProtocol: Sendable {
    func callAsFunction(district: District, appState: Shared<AppState?>) async throws -> District
}

struct SaveDistrictUseCase: SaveDistrictUseCaseProtocol {
    @Dependency(DistrictDataFetcherKey.self) private var dataFetcher

    func callAsFunction(district: District, appState: Shared<AppState?>) async throws -> District {
        let sessionId = appState.withLock { $0?.sessionId }
        let response = try await dataFetcher.update(district: district)
        appState.withLock { current in
            guard let sessionId,
                var updated = current,
                updated.sessionId == sessionId,
                updated.festivalState.festival.id == response.festivalId
            else { return }
            if response.isActive {
                updated.festivalState.upsertDistrict(response)
            } else {
                updated.festivalState.districts.removeAll { $0.id == response.id }
                updated.festivalState.removeFloatLocation(for: response.id)
                if updated.districtState?.districtId == response.id {
                    updated.districtLoadRequestId = UUID()
                    updated.districtState = nil
                }
                if updated.routeState?.route.districtId == response.id {
                    updated.routeLoadRequestId = UUID()
                    updated.routeState = nil
                }
            }
            current = updated
        }
        return response
    }
}

enum SaveDistrictUseCaseKey: DependencyKey {
    static let liveValue: any SaveDistrictUseCaseProtocol = SaveDistrictUseCase()
}
