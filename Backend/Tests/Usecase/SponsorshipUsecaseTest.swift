import Foundation
import Dependencies
import Shared
import Testing
@testable import Backend

struct SponsorshipUsecaseTest {
    @Test("公開一覧はPlatinum・Gold・Silver、各ランクは名前順で内部情報を含めない")
    func publicSponsorshipsAreSortedAndRedacted() async throws {
        let edition = Edition(id: "edition-2026", festivalId: "festival-1", year: 2026)
        let items = [
            makeSponsorship("silver-b", edition: edition, name: "Beta", plan: .silver),
            makeSponsorship("gold-a", edition: edition, name: "Alpha", plan: .gold, owner: "private-owner"),
            makeSponsorship("platinum-z", edition: edition, name: "Alpha", plan: .platinum, owner: "private-owner-2"),
            makeSponsorship("platinum-b", edition: edition, name: "Beta", plan: .platinum, owner: "private-owner-4"),
            makeSponsorship("platinum-a", edition: edition, name: "Alpha", plan: .platinum, owner: "private-owner-3"),
            makeSponsorship("silver-a", edition: edition, name: "Alpha", plan: .silver),
            makeSponsorship("revoked", edition: edition, name: "Hidden", plan: .platinum, revoked: true)
        ]
        let result = try await withUsecase(edition: edition, sponsorships: items) {
            try await $0.publicSponsorships(festivalId: edition.festivalId)
        }

        #expect(
            result.credits.map(\.id) == ["platinum-a", "platinum-z", "platinum-b", "gold-a", "silver-a", "silver-b"])
        let json = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        #expect(!json.contains("private-owner"))
        #expect(!json.contains("transaction"))
        #expect(!json.contains("storeId"))
    }

    @Test("募集数は有効なPlatinum広告主数で、20件を超えても全件数を返す")
    func availabilityCountsAllActivePlatinumSponsors() async throws {
        let edition = Edition(id: "edition-2026", festivalId: "festival-1", year: 2026)
        let sponsors =
            (0..<23).map {
                makeSponsorship(
                    "sponsor-\($0)", edition: edition, name: "Sponsor \($0)", plan: .platinum, owner: "owner-\($0)")
            } + [
                makeSponsorship(
                    "revoked", edition: edition, name: "Revoked", plan: .platinum, owner: "old-owner", revoked: true)
            ]

        let result = try await withUsecase(edition: edition, sponsorships: sponsors) {
            try await $0.availability(festivalId: edition.festivalId)
        }

        #expect(result.editionId == edition.id)
        #expect(result.platinumCount == 23)
    }

    @Test("広告主本人の協賛一覧は当年度だけを返す")
    func advertiserSponsorshipsOnlyReturnCurrentEditions() async throws {
        let current = Edition(id: "edition-current", festivalId: "festival-current", year: 2026)
        let old = Edition(id: "edition-old", festivalId: "festival-old", year: 2025)
        let currentFirst = makeSponsorship(
            "current-a", edition: current, name: "Current A", plan: .gold, owner: "owner")
        let currentSecond = makeSponsorship(
            "current-b", edition: current, name: "Current B", plan: .gold, owner: "owner")
        let revoked = makeSponsorship(
            "revoked", edition: current, name: "Revoked", plan: .platinum, owner: "owner", revoked: true)
        let missingEdition = Sponsorship(
            id: "missing-edition", editionId: "edition-missing", ownerId: "owner", name: "Missing",
            plan: .gold, grantedAt: Date(timeIntervalSince1970: 100)
        )
        let missingActiveEdition = Edition(id: "edition-no-active", festivalId: "festival-no-active", year: 2026)
        let repository = SponsorshipRepositorySpy(sponsorships: [
            currentSecond, currentFirst, revoked,
            makeSponsorship("old", edition: old, name: "Old", plan: .platinum, owner: "owner"),
            missingEdition,
            makeSponsorship("no-active", edition: missingActiveEdition, name: "No active", plan: .gold, owner: "owner")
        ])
        let activeEditions = ActiveEditionRepositorySpy(getHandler: { festivalId in
            switch festivalId {
            case current.festivalId: return ActiveEdition(festivalId: festivalId, editionId: current.id)
            case old.festivalId: return ActiveEdition(festivalId: festivalId, editionId: "edition-next")
            default: return nil
            }
        })
        let editionRepository = EditionRepositorySpy(getHandler: { id in
            [current, old, missingActiveEdition].first(where: { $0.id == id })
        })

        let result = try await withDependencies {
            $0[SponsorshipRepositoryKey.self] = repository
            $0[ActiveEditionRepositoryKey.self] = activeEditions
            $0[EditionRepositoryKey.self] = editionRepository
        } operation: {
            try await SponsorshipUsecase().advertiserSponsorships(user: .advertiser("owner"))
        }

        #expect(result.map(\.festivalId) == [current.festivalId, current.festivalId])
        #expect(result.map(\.sponsorship.id) == ["current-a", "current-b"])
    }

    @Test("購入履歴は認証された広告主の全祭典購入だけを返し旧Credit行を除く")
    func advertiserPurchasesArePrivateAndSponsorshipOnly() async throws {
        let currentPurchase = PurchaseHistoryItem(
            transactionId: "tx-current", productId: "sponsorship.gold.single",
            purchasedAt: Date(timeIntervalSince1970: 100), plan: .gold,
            festivalId: "festival-1", editionId: "edition-2026"
        )
        let legacyPurchase = PurchaseHistoryItem(
            transactionId: "tx-legacy", productId: "credit-500", creditedAmount: 500,
            purchasedAt: Date(timeIntervalSince1970: 50)
        )
        let purchases = PurchaseRepositorySpy(advertiserHistoryItems: [currentPurchase, legacyPurchase])
        let result = try await withDependencies {
            $0[PurchaseRepositoryKey.self] = purchases
        } operation: {
            try await SponsorshipUsecase().advertiserPurchases(user: .advertiser("owner-1"))
        }

        #expect(result == [currentPurchase])
        #expect(await purchases.advertiserHistoryOwners == ["owner-1"])
        await #expect(throws: Error.unauthorized("広告主としてログインしてください。")) {
            try await withDependencies {
                $0[PurchaseRepositoryKey.self] = purchases
            } operation: {
                try await SponsorshipUsecase().advertiserPurchases(user: .guest)
            }
        }
    }

    @Test("公開一覧の読み取りにActiveEditionがない祭典を有効化しない")
    func publicSponsorshipsRequireAnActiveEdition() async {
        await #expect(throws: Error.notFound("祭典の有効年度が設定されていません。")) {
            try await withUsecase(edition: nil, sponsorships: []) {
                try await $0.publicSponsorships(festivalId: "festival-1")
            }
        }
    }

    @Test("Editionの祭典IDが要求と異なる場合は公開一覧に返さない")
    func publicSponsorshipsRejectsEditionFromAnotherFestival() async {
        let wrongEdition = Edition(id: "edition-wrong", festivalId: "festival-other", year: 2026)
        let active = ActiveEditionRepositorySpy(getHandler: { festivalId in
            ActiveEdition(festivalId: festivalId, editionId: wrongEdition.id)
        })
        await #expect(throws: Error.notFound("祭典の有効年度が設定されていません。")) {
            try await withDependencies {
                $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy()
                $0[ActiveEditionRepositoryKey.self] = active
                $0[EditionRepositoryKey.self] = EditionRepositorySpy(getHandler: { _ in wrongEdition })
            } operation: {
                try await SponsorshipUsecase().publicSponsorships(festivalId: "festival-1")
            }
        }
    }

    @Test("広告主以外のロールでは本人協賛を返さない")
    func advertiserSponsorshipsRejectsNonAdvertiserRole() async {
        await #expect(throws: Error.forbidden("広告主としてログインしてください。")) {
            try await withDependencies {
                $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy()
            } operation: {
                try await SponsorshipUsecase().advertiserSponsorships(user: .headquarter("hq-1"))
            }
        }
    }

    @Test("広告主購入履歴も広告主以外のロールでは拒否する")
    func advertiserPurchasesRejectsNonAdvertiserRole() async {
        await #expect(throws: Error.forbidden("広告主としてログインしてください。")) {
            try await withDependencies {
                $0[PurchaseRepositoryKey.self] = PurchaseRepositorySpy()
            } operation: {
                try await SponsorshipUsecase().advertiserPurchases(user: .headquarter("hq-1"))
            }
        }
    }

    @Test("非参加町管理者は広告主GETでもGuest相当の401となる")
    func advertiserPurchasesRejectsInactiveDistrictAsGuest() async {
        var district = District.mock(id: "district-1", festivalId: "festival-1")
        district.isActive = false

        await #expect(throws: Error.unauthorized("広告主としてログインしてください。")) {
            try await withDependencies {
                $0[PurchaseRepositoryKey.self] = PurchaseRepositorySpy()
                $0[DistrictRepositoryKey.self] = DistrictRepositorySpy(districts: [district])
            } operation: {
                try await SponsorshipUsecase().advertiserPurchases(user: .district(district.id))
            }
        }
    }

    @Test("空の広告主IDは本人協賛・購入履歴の両方で拒否する")
    func emptyAdvertiserIdIsRejected() async {
        await #expect(throws: Error.forbidden("広告主としてログインしてください。")) {
            try await withDependencies {
                $0[SponsorshipRepositoryKey.self] = SponsorshipRepositorySpy()
            } operation: {
                try await SponsorshipUsecase().advertiserSponsorships(user: .advertiser(""))
            }
        }
        await #expect(throws: Error.forbidden("広告主としてログインしてください。")) {
            try await withDependencies {
                $0[PurchaseRepositoryKey.self] = PurchaseRepositorySpy()
            } operation: {
                try await SponsorshipUsecase().advertiserPurchases(user: .advertiser(""))
            }
        }
    }
}

private func withUsecase<T>(
    edition: Edition?,
    sponsorships: [Sponsorship],
    operation: (SponsorshipUsecase) async throws -> T
) async throws -> T {
    let repository = SponsorshipRepositorySpy(sponsorships: sponsorships)
    let editions = EditionRepositorySpy(getHandler: { id in id == edition?.id ? edition : nil })
    let active = ActiveEditionRepositorySpy(getHandler: { festivalId in
        guard let edition, edition.festivalId == festivalId else { return nil }
        return ActiveEdition(festivalId: festivalId, editionId: edition.id)
    })
    return try await withDependencies {
        $0[SponsorshipRepositoryKey.self] = repository
        $0[EditionRepositoryKey.self] = editions
        $0[ActiveEditionRepositoryKey.self] = active
    } operation: {
        try await operation(SponsorshipUsecase())
    }
}

private func makeSponsorship(
    _ id: String,
    edition: Edition,
    name: String,
    plan: SponsorshipPlan,
    owner: String? = nil,
    revoked: Bool = false
) -> Sponsorship {
    Sponsorship(
        id: id,
        editionId: edition.id,
        ownerId: owner,
        name: name,
        plan: plan,
        grantedAt: Date(timeIntervalSince1970: 100),
        revokedAt: revoked ? Date(timeIntervalSince1970: 200) : nil,
        sourceTransactionIds: ["internal-transaction"]
    )
}
