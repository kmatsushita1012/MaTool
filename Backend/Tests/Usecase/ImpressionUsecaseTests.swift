import Dependencies
import Foundation
import Shared
import Testing
@testable import Backend

struct ImpressionUsecaseTests {
    private let secret = String(repeating: "s", count: 32)

    @Test("有効な表示tokenは対象店舗・年度のImpressionを記録する")
    func validReportRecordsExpectedStore() async throws {
        let store = makeStore()
        let repository = RecordingImpressionRepositorySpy()
        let token = try makeToken(store: store, id: "impression-1", placement: .banner)

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = AdvertisingEnvironment(environment: [
                "ADVERTISEMENT_IMPRESSION_TOKEN_SECRET": secret
            ])
            $0[StoreRepositoryKey.self] = StoreRepositorySpy(store: store)
            $0.installCurrentEdition()
            $0[ImpressionRepositoryKey.self] = repository
        } operation: {
            try await ImpressionUsecase().report(
                .init(
                    impressionId: "impression-1", impressionToken: token
                ))
        }

        let records = await repository.records
        #expect(records.count == 1)
        #expect(records.first?.id == "impression-1")
        #expect(records.first?.storeId == store.id)
        #expect(records.first?.editionId == "edition-1")
        #expect(records.first?.placement == .banner)
    }

    @Test("表示tokenのimpressionIdとリクエストのIDが異なる場合は記録しない")
    func mismatchedImpressionIDIsRejectedBeforeLookup() async throws {
        let store = makeStore()
        let repository = RecordingImpressionRepositorySpy()
        let token = try makeToken(store: store, id: "signed-id", placement: .banner)

        do {
            try await withDependencies {
                $0[AdvertisingEnvironmentKey.self] = AdvertisingEnvironment(environment: [
                    "ADVERTISEMENT_IMPRESSION_TOKEN_SECRET": secret
                ])
                $0[StoreRepositoryKey.self] = StoreRepositorySpy(store: store)
                $0.installCurrentEdition()
                $0[ImpressionRepositoryKey.self] = repository
            } operation: {
                try await ImpressionUsecase().report(
                    .init(
                        impressionId: "different-id", impressionToken: token
                    ))
            }
            Issue.record("署名された表示IDとの不一致が受け入れられた")
        } catch {
            #expect((error as? Application.Error)?.localizedDescription == "表示実績 token の対象が一致しません。")
        }
        #expect(await repository.records.isEmpty)
    }

    @Test("署名された店舗が存在しなければ表示実績を記録しない")
    func missingStoreFailsWithoutRecording() async throws {
        let store = makeStore()
        let repository = RecordingImpressionRepositorySpy()
        let token = try makeToken(store: store, id: "impression-2", placement: .banner)

        do {
            try await withDependencies {
                $0[AdvertisingEnvironmentKey.self] = AdvertisingEnvironment(environment: [
                    "ADVERTISEMENT_IMPRESSION_TOKEN_SECRET": secret
                ])
                $0[StoreRepositoryKey.self] = StoreRepositorySpy()
                $0.installCurrentEdition()
                $0[ImpressionRepositoryKey.self] = repository
            } operation: {
                try await ImpressionUsecase().report(
                    .init(
                        impressionId: "impression-2", impressionToken: token
                    ))
            }
            Issue.record("存在しない店舗への表示実績が成功してしまった")
        } catch {
            #expect((error as? Application.Error)?.localizedDescription == "表示対象の店舗が見つかりません。")
        }
        #expect(await repository.records.isEmpty)
    }

    @Test("非承認店舗・所有者停止中・広告画像未設定はそれぞれ表示実績を記録しない")
    func inactiveStoreDoesNotRecord() async throws {
        let cases = [
            makeStore(moderationStatus: .suspended, interstitialImagePath: "https://cdn.example/full.jpg"),
            makeStore(ownerPaused: true, interstitialImagePath: "https://cdn.example/full.jpg"),
            makeStore(),
        ]
        for (index, store) in cases.enumerated() {
            let repository = RecordingImpressionRepositorySpy()
            let impressionID = "impression-\(index)"
            let token = try makeToken(store: store, id: impressionID, placement: .interstitial)
            try await withDependencies {
                $0[AdvertisingEnvironmentKey.self] = AdvertisingEnvironment(environment: [
                    "ADVERTISEMENT_IMPRESSION_TOKEN_SECRET": secret
                ])
                $0[StoreRepositoryKey.self] = StoreRepositorySpy(store: store)
                $0.installCurrentEdition()
                $0[ImpressionRepositoryKey.self] = repository
            } operation: {
                try await ImpressionUsecase().report(
                    .init(
                        impressionId: impressionID, impressionToken: token
                    ))
            }
            #expect(await repository.records.isEmpty)
        }
    }

    @Test("全画面広告の有効な表示はinterstitialの表示実績を記録する")
    func eligibleInterstitialIsRecorded() async throws {
        let store = makeStore(interstitialImagePath: "https://cdn.example/full.jpg")
        let repository = RecordingImpressionRepositorySpy()
        let token = try makeToken(store: store, id: "impression-full", placement: .interstitial)
        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = AdvertisingEnvironment(environment: [
                "ADVERTISEMENT_IMPRESSION_TOKEN_SECRET": secret
            ])
            $0[StoreRepositoryKey.self] = StoreRepositorySpy(store: store)
            $0.installCurrentEdition()
            $0[ImpressionRepositoryKey.self] = repository
        } operation: {
            try await ImpressionUsecase().report(
                .init(
                    impressionId: "impression-full", impressionToken: token
                ))
        }
        let records = await repository.records
        #expect(records.count == 1)
        #expect(records.first?.placement == .interstitial)
    }

    @Test("年度切替後のtokenは正常終了しImpressionを記録しない")
    func previousEditionTokenIsIgnored() async throws {
        let store = makeStore()
        let repository = RecordingImpressionRepositorySpy()
        let token = try makeToken(store: store, id: "old-edition", placement: .banner, editionId: "edition-old")

        try await withDependencies {
            $0[AdvertisingEnvironmentKey.self] = AdvertisingEnvironment(environment: [
                "ADVERTISEMENT_IMPRESSION_TOKEN_SECRET": secret
            ])
            $0[StoreRepositoryKey.self] = StoreRepositorySpy(store: store)
            $0[ImpressionRepositoryKey.self] = repository
            $0[ActiveEditionRepositoryKey.self] = ActiveEditionRepositorySpy(getHandler: { festivalId in
                ActiveEdition(festivalId: festivalId, editionId: "edition-current")
            })
            $0[EditionRepositoryKey.self] = EditionRepositorySpy(getHandler: { id in
                Edition(id: id, festivalId: "festival-1", year: 2027)
            })
        } operation: {
            try await ImpressionUsecase().report(.init(impressionId: "old-edition", impressionToken: token))
        }

        #expect(await repository.records.isEmpty)
    }

    @Test("無効な署名tokenは店舗参照前に拒否する")
    func invalidTokenCannotBeReported() async {
        let repository = RecordingImpressionRepositorySpy()
        do {
            try await withDependencies {
                $0[AdvertisingEnvironmentKey.self] = AdvertisingEnvironment(environment: [
                    "ADVERTISEMENT_IMPRESSION_TOKEN_SECRET": secret
                ])
                $0[StoreRepositoryKey.self] = StoreRepositorySpy()
                $0.installCurrentEdition()
                $0[ImpressionRepositoryKey.self] = repository
            } operation: {
                try await ImpressionUsecase().report(
                    .init(
                        impressionId: "impression-4", impressionToken: "invalid"
                    ))
            }
            Issue.record("不正なtokenが受け入れられた")
        } catch {
            #expect((error as? Application.Error)?.localizedDescription == "広告表示 token が不正です。")
        }
        #expect(await repository.records.isEmpty)
    }

    private func makeStore(
        ownerPaused: Bool = false,
        moderationStatus: ModerationStatus = .approved,
        interstitialImagePath: String? = nil
    ) -> Store {
        Store(
            id: "store-1",
            festivalId: "festival-1",
            ownerId: "owner-1",
            purchaseAccountToken: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "Cafe",
            businessHours: "",
            bannerImagePath: "https://cdn.example/banner.jpg",
            interstitialImagePath: interstitialImagePath,
            ownerPaused: ownerPaused,
            moderationStatus: moderationStatus
        )
    }

    private func makeToken(
        store: Store,
        id: String,
        placement: StoreAdPlacement,
        editionId: Edition.ID = "edition-1"
    ) throws -> String {
        try ImpressionToken(secret: secret).sign(
            .init(
                impressionId: id,
                storeId: store.id,
                festivalId: store.festivalId,
                editionId: editionId,
                placement: placement,
                expiresAt: Date().addingTimeInterval(300)
            ))
    }
}

private actor RecordingImpressionRepositorySpy: ImpressionRepositoryProtocol {
    struct Recorded: Sendable {
        let id: String
        let storeId: String
        let editionId: String
        let placement: StoreAdPlacement
    }

    private(set) var records: [Recorded] = []

    func record(
        impressionId: String,
        storeId: Store.ID,
        editionId: Edition.ID,
        placement: StoreAdPlacement,
        recordedAt: Date
    ) async throws {
        records.append(.init(id: impressionId, storeId: storeId, editionId: editionId, placement: placement))
    }

    func delete(editionId: Edition.ID) async throws {}
}

private extension DependencyValues {
    mutating func installCurrentEdition() {
        self[ActiveEditionRepositoryKey.self] = ActiveEditionRepositorySpy(getHandler: { festivalId in
            ActiveEdition(festivalId: festivalId, editionId: "edition-1")
        })
        self[EditionRepositoryKey.self] = EditionRepositorySpy(getHandler: { id in
            Edition(id: id, festivalId: "festival-1", year: 2026)
        })
    }
}
