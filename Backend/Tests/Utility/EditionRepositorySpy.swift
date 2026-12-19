import Shared
@testable import Backend

final class EditionRepositorySpy: EditionRepositoryProtocol, @unchecked Sendable {
    init(
        getHandler: @escaping (Edition.ID) async throws -> Edition? = { _ in nil },
        getByYearHandler: @escaping (Festival.ID, Int) async throws -> Edition? = { _, _ in nil },
        queryHandler: @escaping (Festival.ID) async throws -> [Edition] = { _ in [] },
        postHandler: @escaping (Edition) async throws -> Edition = { $0 },
        acquireWriteLockHandler: (
            (Festival.ID, Int, Edition.ID, Bool) async throws -> EditionWriteLock
        )? = nil
    ) {
        self.getHandler = getHandler
        self.getByYearHandler = getByYearHandler
        self.queryHandler = queryHandler
        self.postHandler = postHandler
        self.acquireWriteLockHandler = acquireWriteLockHandler
    }

    private(set) var getCallCount = 0
    private let getHandler: (Edition.ID) async throws -> Edition?
    private(set) var getByYearCallCount = 0
    private let getByYearHandler: (Festival.ID, Int) async throws -> Edition?
    private(set) var queryCallCount = 0
    private let queryHandler: (Festival.ID) async throws -> [Edition]
    private(set) var postCallCount = 0
    private let postHandler: (Edition) async throws -> Edition
    private let acquireWriteLockHandler: ((Festival.ID, Int, Edition.ID, Bool) async throws -> EditionWriteLock)?

    func get(id: Edition.ID) async throws -> Edition? {
        getCallCount += 1
        return try await getHandler(id)
    }

    func get(festivalId: Festival.ID, year: Int) async throws -> Edition? {
        getByYearCallCount += 1
        return try await getByYearHandler(festivalId, year)
    }

    func query(by festivalId: Festival.ID) async throws -> [Edition] {
        queryCallCount += 1
        return try await queryHandler(festivalId)
    }

    func post(_ edition: Edition) async throws -> Edition {
        postCallCount += 1
        return try await postHandler(edition)
    }

    private(set) var acquiredLocks: [EditionWriteLock] = []
    private(set) var acquiredForDeletion: [Bool] = []
    func acquireWriteLock(
        festivalId: Festival.ID,
        year: Int,
        expectedEditionId: Edition.ID,
        forDeletion: Bool
    ) async throws -> EditionWriteLock {
        acquiredForDeletion.append(forDeletion)
        if let acquireWriteLockHandler {
            let lock = try await acquireWriteLockHandler(festivalId, year, expectedEditionId, forDeletion)
            acquiredLocks.append(lock)
            return lock
        }
        let lock = EditionWriteLock(editionId: expectedEditionId, token: "lock-\(acquiredLocks.count)")
        acquiredLocks.append(lock)
        return lock
    }

    private(set) var releasedLocks: [EditionWriteLock] = []
    func releaseWriteLock(_ lock: EditionWriteLock, festivalId: Festival.ID, year: Int) async throws {
        _ = festivalId
        _ = year
        releasedLocks.append(lock)
    }

    private(set) var deletedEditions: [(festivalId: Festival.ID, year: Int, editionId: Edition.ID)] = []
    func delete(
        festivalId: Festival.ID,
        year: Int,
        expectedEditionId: Edition.ID,
        lock: EditionWriteLock
    ) async throws {
        _ = lock
        deletedEditions.append((festivalId, year, expectedEditionId))
    }
}
