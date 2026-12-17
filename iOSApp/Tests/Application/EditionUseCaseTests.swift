import Dependencies
import Shared
import Testing
@testable import iOSApp

struct EditionUseCaseTests {
    @Test("一覧取得・作成・年度取得をEditionDataFetcherへ委譲する")
    func forwardsEditionReadsAndCreate() async throws {
        let edition = Edition(id: "edition-2026", festivalId: "festival", year: 2026)
        let pack = EditionPack(edition: edition, periods: [])
        let fetcher = EditionDataFetcherSpy(
            list: EditionListResponse(editions: [edition], activeEditionId: edition.id),
            pack: pack,
            activeEdition: ActiveEdition(festivalId: edition.festivalId, editionId: edition.id),
            createdPack: pack
        )
        let useCase = withDependencies {
            $0[EditionDataFetcherKey.self] = fetcher
        } operation: {
            EditionUseCase()
        }

        #expect(try await useCase.fetchList(festivalID: edition.festivalId).editions == [edition])
        #expect(try await useCase.create(festivalID: edition.festivalId, year: 2026) == pack)
        #expect(try await useCase.fetch(festivalID: edition.festivalId, year: 2026) == pack)
        #expect(
            await fetcher.calls() == [
                .fetchList(edition.festivalId), .create(edition.festivalId, 2026), .fetch(edition.festivalId, 2026)
            ])
    }
}
