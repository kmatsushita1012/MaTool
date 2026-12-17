import Foundation
import Shared
@testable import iOSApp

actor ControlledLocationDataFetcherSpy: LocationDataFetcherProtocol {
    private let fetchResponses: [[FloatLocation]]
    private let updateResponse: FloatLocation
    private var fetchContinuations: [Int: CheckedContinuation<[FloatLocation], Error>] = [:]
    private var fetchCountWaiters: [(Int, CheckedContinuation<Void, Never>)] = []
    private var startedFetchCount = 0
    private var operations: [String] = []

    init(fetchResponses: [[FloatLocation]], updateResponse: FloatLocation) {
        self.fetchResponses = fetchResponses
        self.updateResponse = updateResponse
    }

    func recordedCalls() -> [String] { operations }

    func waitForFetchCount(_ count: Int) async {
        guard startedFetchCount < count else { return }
        await withCheckedContinuation { continuation in
            fetchCountWaiters.append((count, continuation))
        }
    }

    func completeFetch(at index: Int) {
        guard fetchResponses.indices.contains(index),
            let continuation = fetchContinuations.removeValue(forKey: index)
        else { return }
        continuation.resume(returning: fetchResponses[index])
    }

    func fetchAll(festivalId: Festival.ID) async throws -> [FloatLocation] {
        let index = startedFetchCount
        startedFetchCount += 1
        operations.append("fetchAll:\(festivalId)")
        let readyWaiters = fetchCountWaiters.filter { $0.0 <= startedFetchCount }
        fetchCountWaiters.removeAll { $0.0 <= startedFetchCount }
        readyWaiters.forEach { $0.1.resume() }
        return try await withCheckedThrowingContinuation { continuation in
            fetchContinuations[index] = continuation
        }
    }

    func refreshAll(festivalId: Festival.ID) async throws -> [FloatLocation] {
        let index = startedFetchCount
        startedFetchCount += 1
        operations.append("refreshAll:\(festivalId)")
        let readyWaiters = fetchCountWaiters.filter { $0.0 <= startedFetchCount }
        fetchCountWaiters.removeAll { $0.0 <= startedFetchCount }
        readyWaiters.forEach { $0.1.resume() }
        return try await withCheckedThrowingContinuation { continuation in
            fetchContinuations[index] = continuation
        }
    }

    func fetch(districtId: District.ID) async throws -> FloatLocation? {
        operations.append("fetch:\(districtId)")
        return nil
    }

    func update(_ location: FloatLocation) async throws -> FloatLocation {
        operations.append("update:\(location.id)")
        return updateResponse
    }

    func delete(districtId: District.ID) async throws {
        operations.append("delete:\(districtId)")
    }
}
