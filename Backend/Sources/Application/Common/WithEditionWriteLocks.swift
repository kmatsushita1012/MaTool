import Shared

func withEditionWriteLocks<T>(
    editions: [Edition],
    editionRepository: any EditionRepositoryProtocol,
    operation: () async throws -> T
) async throws -> T {
    let uniqueEditions = Dictionary(editions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let orderedEditions = uniqueEditions.values.sorted {
        if $0.festivalId != $1.festivalId { return $0.festivalId < $1.festivalId }
        if $0.year != $1.year { return $0.year < $1.year }
        return $0.id < $1.id
    }
    var acquired: [(edition: Edition, lock: EditionWriteLock)] = []

    do {
        for edition in orderedEditions {
            let lock = try await editionRepository.acquireWriteLock(
                festivalId: edition.festivalId,
                year: edition.year,
                expectedEditionId: edition.id,
                forDeletion: false
            )
            acquired.append((edition, lock))
        }

        let result = try await operation()
        for entry in acquired.reversed() {
            try await editionRepository.releaseWriteLock(
                entry.lock,
                festivalId: entry.edition.festivalId,
                year: entry.edition.year
            )
        }
        return result
    } catch {
        for entry in acquired.reversed() {
            try? await editionRepository.releaseWriteLock(
                entry.lock,
                festivalId: entry.edition.festivalId,
                year: entry.edition.year
            )
        }
        throw error
    }
}
