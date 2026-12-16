import Dependencies
import Foundation
import Shared

enum AdvertisementUsecaseKey: DependencyKey {
    static let liveValue: any AdvertisementUsecaseProtocol = AdvertisementUsecase()
}

protocol AdvertisementUsecaseProtocol: Sendable {
    func next(festivalId: Festival.ID, placement: StoreAdPlacement) async throws -> AdCandidate?
    func report(_ request: AdvertisementReportRequest) async throws
}

struct AdvertisementUsecase: AdvertisementUsecaseProtocol {
    @Dependency(\.advertisingEnvironment) var advertisingEnvironment
    @Dependency(StoreRepositoryKey.self) var stores
    @Dependency(FestivalRepositoryKey.self) var festivals
    @Dependency(ActiveEditionRepositoryKey.self) var activeEditions
    @Dependency(EditionRepositoryKey.self) var editions
    @Dependency(SponsorshipRepositoryKey.self) var sponsorships
    @Dependency(ReportNotificationClientKey.self) var notifications
    @Dependency(AdvertisementRandomIndexKey.self) var randomIndex

    func next(festivalId: Festival.ID, placement: StoreAdPlacement) async throws -> AdCandidate? {
        guard try await festivals.get(id: festivalId) != nil else { throw Error.notFound("指定された祭典が見つかりません。") }
        guard
            let edition = try await resolveActiveEdition(
                festivalId: festivalId,
                activeEditionRepository: activeEditions,
                editionRepository: editions
            )
        else { return nil }
        let eligibleOwners = Set(
            try await sponsorships.query(editionId: edition.id)
                .filter { $0.plan == .platinum && $0.revokedAt == nil }
                .compactMap(\.ownerId))
        let candidates = try await stores.stores(in: festivalId)
            .filter { eligibleOwners.contains($0.ownerId) && $0.moderationStatus == .approved && !$0.ownerPaused }
            .compactMap { store -> (Store, String)? in
                let image = placement == .banner ? store.bannerImagePath : store.interstitialImagePath
                guard let image else { return nil }
                return (store, image)
            }

        let grouped = Dictionary(grouping: candidates, by: { $0.0.ownerId })
        let ownerGroups = grouped.keys.sorted().compactMap { ownerId -> [(Store, String)]? in
            grouped[ownerId]?.sorted { $0.0.id < $1.0.id }
        }
        guard !ownerGroups.isEmpty else { return nil }
        let selectedGroup = ownerGroups[randomIndex(ownerGroups.count)]
        let (selected, imagePath) = selectedGroup[randomIndex(selectedGroup.count)]

        let now = Date()
        let impressionId = UUID().uuidString.lowercased()
        let payload = ImpressionTokenPayload(
            impressionId: impressionId,
            storeId: selected.id,
            festivalId: selected.festivalId,
            editionId: edition.id,
            placement: placement,
            expiresAt: now.addingTimeInterval(120)
        )
        let token = try ImpressionToken(secret: advertisingEnvironment.impressionTokenSecret).sign(payload)
        return AdCandidate(
            storeId: selected.id,
            festivalId: selected.festivalId,
            editionId: edition.id,
            placement: placement,
            imagePath: imagePath,
            updatedAt: selected.updatedAt,
            impressionId: impressionId,
            impressionToken: token
        )
    }

    func report(_ request: AdvertisementReportRequest) async throws {
        let reason = request.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty, reason.count <= 1_000 else {
            throw Error.badRequest("通報理由は1〜1000文字で入力してください。")
        }
        guard let store = try await stores.find(id: request.storeId) else {
            throw Error.notFound("通報対象の店舗が見つかりません。")
        }
        try await notifications.notify(
            storeId: store.id,
            festivalId: store.festivalId,
            placement: request.placement,
            reason: reason,
            receivedAt: Date()
        )
    }
}
