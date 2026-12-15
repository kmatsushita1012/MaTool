import Dependencies
import Shared
import Testing
@testable import iOSApp

struct AutoCreateEditionUseCaseTests {
    @Test("有効な年度コピーは日程を同じ月・週・曜日へ移して保存する")
    func copiesPeriodsToMatchingWeekdays() async throws {
        let source = Edition(id: "source", festivalId: "festival", year: 2025)
        let sourcePeriod = Period(
            id: "source-period", editionId: source.id, title: "昼",
            date: SimpleDate(year: 2025, month: 10, day: 11),
            start: SimpleTime(hour: 9, minute: 0), end: SimpleTime(hour: 12, minute: 0)
        )
        let createdEdition = Edition(id: "created", festivalId: "festival", year: 2026)
        let sourcePack = EditionPack(edition: source, periods: [sourcePeriod])
        let fetcher = EditionDataFetcherSpy(
            list: EditionListResponse(editions: [source], activeEditionId: source.id),
            pack: sourcePack,
            activeEdition: ActiveEdition(festivalId: "festival", editionId: source.id),
            createdPack: EditionPack(edition: createdEdition, periods: [])
        )
        let usecase = withDependencies {
            $0[EditionDataFetcherKey.self] = fetcher
        } operation: {
            AutoCreateEditionUseCase()
        }

        let result = try await usecase(
            sourceEdition: source,
            targetYear: 2026
        )

        #expect(result.edition == createdEdition)
        #expect(result.periods.count == 1)
        #expect(result.periods[0].editionId == createdEdition.id)
        #expect(result.periods[0].title == sourcePeriod.title)
        #expect(result.periods[0].date == SimpleDate(year: 2026, month: 10, day: 10))
        #expect(result.periods[0].start == sourcePeriod.start)
        #expect(result.periods[0].end == sourcePeriod.end)
        #expect(result.periods[0].id != sourcePeriod.id)
        #expect(
            await fetcher.calls() == [
                .fetch("festival", 2025), .create("festival", 2026), .update(2026, [result.periods[0].id]),
            ])
    }

    @Test("コピー元に日程がない場合は年度を作成しない")
    func rejectsEditionWithoutPeriods() async {
        let source = Edition(id: "source", festivalId: "festival", year: 2025)
        let fetcher = makeFetcher(edition: source, periods: [])
        let usecase = withDependencies {
            $0[EditionDataFetcherKey.self] = fetcher
        } operation: {
            AutoCreateEditionUseCase()
        }

        await #expect(throws: AppError.validation(.badRequest("コピー元の年度に日程がありません。"))) {
            try await usecase(sourceEdition: source, targetYear: 2026)
        }
        #expect(await fetcher.calls() == [.fetch("festival", 2025)])
    }

    @Test("第N曜日を対象年度に作れない日程は拒否する")
    func rejectsDateWithoutMatchingWeekday() async {
        let source = Edition(id: "source", festivalId: "festival", year: 2020)
        let period = Period(
            id: "fifth-sunday", editionId: source.id, title: "最終日",
            date: SimpleDate(year: 2020, month: 2, day: 24),
            start: SimpleTime(hour: 9, minute: 0), end: SimpleTime(hour: 12, minute: 0)
        )
        let fetcher = makeFetcher(edition: source, periods: [period])
        let usecase = withDependencies {
            $0[EditionDataFetcherKey.self] = fetcher
        } operation: {
            AutoCreateEditionUseCase()
        }

        await #expect(throws: AppError.validation(.badRequest("コピー元の日程を指定年度に同じ月・第N曜日で移せません。"))) {
            try await usecase(sourceEdition: source, targetYear: 2021)
        }
        #expect(await fetcher.calls() == [.fetch("festival", 2020)])
    }

    @Test("Edition取得・作成・保存の各失敗を伝える")
    func forwardsFetcherFailures() async {
        let source = Edition(id: "source", festivalId: "festival", year: 2025)
        let period = Period(
            id: "period", editionId: source.id, title: "昼",
            date: SimpleDate(year: 2025, month: 10, day: 11),
            start: SimpleTime(hour: 9, minute: 0), end: SimpleTime(hour: 12, minute: 0)
        )
        let error = AppError.be(.network("offline"))
        let fetchFailure = makeFetcher(edition: source, periods: [period], failure: .fetch, error: error)
        let createFailure = makeFetcher(edition: source, periods: [period], failure: .create, error: error)
        let updateFailure = makeFetcher(edition: source, periods: [period], failure: .update, error: error)
        for fetcher in [fetchFailure, createFailure, updateFailure] {
            let usecase = withDependencies {
                $0[EditionDataFetcherKey.self] = fetcher
            } operation: {
                AutoCreateEditionUseCase()
            }
            await #expect(throws: error) { try await usecase(sourceEdition: source, targetYear: 2026) }
        }
    }

    private func makeFetcher(
        edition: Edition,
        periods: [Period],
        failure: EditionDataFetcherSpy.Operation? = nil,
        error: AppError = .be(.network("offline"))
    ) -> EditionDataFetcherSpy {
        EditionDataFetcherSpy(
            list: EditionListResponse(editions: [edition], activeEditionId: nil),
            pack: EditionPack(edition: edition, periods: periods),
            activeEdition: ActiveEdition(festivalId: edition.festivalId, editionId: edition.id),
            failures: failure.map { [$0: error] } ?? [:],
            createdPack: EditionPack(
                edition: Edition(id: "created", festivalId: edition.festivalId, year: 2027), periods: [])
        )
    }
}
