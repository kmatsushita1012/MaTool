import Shared
@testable import Backend

actor SponsorshipRepositorySpy: SponsorshipRepositoryProtocol {
    private var values: [Sponsorship]
    private(set) var queriedEditionIDs: [Edition.ID] = []

    init(_ values: [Sponsorship] = []) {
        self.values = values
    }

    func query(editionId: Edition.ID) async throws -> [Sponsorship] {
        queriedEditionIDs.append(editionId)
        return values.filter { $0.editionId == editionId }
    }

    func query(ownerId: String) async throws -> [Sponsorship] {
        values.filter { $0.ownerId == ownerId }
    }

    func put(_ sponsorship: Sponsorship) async throws {
        values.removeAll { $0.id == sponsorship.id && $0.editionId == sponsorship.editionId }
        values.append(sponsorship)
    }
}
