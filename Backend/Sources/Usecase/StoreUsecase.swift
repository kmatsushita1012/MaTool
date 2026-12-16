import Dependencies
import Foundation
import Shared

enum StoreUsecaseKey: DependencyKey {
    static let liveValue: any StoreUsecaseProtocol = StoreUsecase()
}

protocol StoreUsecaseProtocol: Sendable {
    func storesOwned(by user: UserRole) async throws -> [Store]
    func create(festivalId: Festival.ID, request: StoreCreateRequest, user: UserRole) async throws -> Store
    func get(id: Store.ID, user: UserRole) async throws -> Store
    func put(id: Store.ID, request: Store, user: UserRole) async throws -> Store
    func publicStores(in festivalId: Festival.ID) async throws -> [PublicStore]
}

struct StoreUsecase: StoreUsecaseProtocol {
    @Dependency(\.advertisingEnvironment) var advertisingEnvironment
    @Dependency(StoreRepositoryKey.self) var stores
    @Dependency(DistrictRepositoryKey.self) var districts
    @Dependency(FestivalRepositoryKey.self) var festivals
    @Dependency(ActiveEditionRepositoryKey.self) var activeEditions
    @Dependency(EditionRepositoryKey.self) var editions
    @Dependency(SponsorshipRepositoryKey.self) var sponsorships

    func storesOwned(by user: UserRole) async throws -> [Store] {
        try await stores.storesOwned(by: advertiserId(user))
    }

    func create(festivalId: Festival.ID, request: StoreCreateRequest, user: UserRole) async throws -> Store {
        let ownerId = try await advertiserId(user)
        try validate(
            name: request.name, address: request.address, businessHours: request.businessHours,
            description: request.description, coordinate: request.coordinate)
        guard try await festivals.get(id: festivalId) != nil else { throw Error.notFound("指定された祭典が見つかりません。") }

        let current = try await stores.storesOwned(by: ownerId)
        guard current.count < advertisingEnvironment.maximumStoresPerOwner else {
            throw Error.conflict("登録できる店舗数の上限に達しています。")
        }

        let now = Date()
        let item = Store(
            id: UUID().uuidString.lowercased(),
            festivalId: festivalId,
            ownerId: ownerId,
            purchaseAccountToken: UUID(),
            name: request.name.trimmingCharacters(in: .whitespacesAndNewlines),
            address: trimmedOptional(request.address),
            coordinate: request.coordinate,
            businessHours: request.businessHours.trimmingCharacters(in: .whitespacesAndNewlines),
            description: trimmedOptional(request.description),
            createdAt: now,
            updatedAt: now
        )
        try await stores.create(item)
        return item
    }

    func get(id: Store.ID, user: UserRole) async throws -> Store {
        let ownerId = try await advertiserId(user)
        guard let item = try await stores.getOwned(id: id, ownerId: ownerId) else {
            throw Error.notFound("指定された店舗が見つかりません。")
        }
        return item
    }

    func put(id: Store.ID, request: Store, user: UserRole) async throws -> Store {
        let ownerId = try await advertiserId(user)
        guard id == request.id else { throw Error.badRequest("URLの店舗IDと送信データの店舗IDが一致しません。") }
        guard let current = try await stores.getOwned(id: id, ownerId: ownerId) else {
            throw Error.notFound("指定された店舗が見つかりません。")
        }
        guard request.ownerId == current.ownerId,
            request.festivalId == current.festivalId,
            request.purchaseAccountToken == current.purchaseAccountToken,
            request.moderationStatus == current.moderationStatus
        else {
            throw Error.badRequest("サーバー管理項目は変更できません。")
        }
        try validate(
            name: request.name, address: request.address, businessHours: request.businessHours,
            description: request.description, coordinate: request.coordinate)

        let imagePaths: (banner: String?, interstitial: String?)
        if current.moderationStatus == .approved {
            imagePaths = try await ImagePathFinalizer().finalizeStoreImages(
                incomingBanner: request.bannerImagePath,
                currentBanner: current.bannerImagePath,
                incomingInterstitial: request.interstitialImagePath,
                currentInterstitial: current.interstitialImagePath,
                storeId: id,
                festivalId: current.festivalId
            )
        } else {
            guard request.bannerImagePath == current.bannerImagePath,
                request.interstitialImagePath == current.interstitialImagePath
            else {
                throw Error.forbidden("掲載停止中は広告画像を変更できません。")
            }
            imagePaths = (current.bannerImagePath, current.interstitialImagePath)
        }

        let now = Date()
        let updated = Store(
            id: current.id,
            festivalId: current.festivalId,
            ownerId: current.ownerId,
            purchaseAccountToken: current.purchaseAccountToken,
            name: request.name.trimmingCharacters(in: .whitespacesAndNewlines),
            address: trimmedOptional(request.address),
            coordinate: request.coordinate,
            businessHours: request.businessHours.trimmingCharacters(in: .whitespacesAndNewlines),
            description: trimmedOptional(request.description),
            bannerImagePath: imagePaths.banner,
            interstitialImagePath: imagePaths.interstitial,
            ownerPaused: request.ownerPaused,
            moderationStatus: current.moderationStatus,
            createdAt: current.createdAt,
            updatedAt: now
        )
        return try await stores.update(updated)
    }

    func publicStores(in festivalId: Festival.ID) async throws -> [PublicStore] {
        guard
            let edition = try await resolveActiveEdition(
                festivalId: festivalId,
                activeEditionRepository: activeEditions,
                editionRepository: editions
            )
        else { return [] }
        let qualifications = try await sponsorships.query(editionId: edition.id)
            .filter { $0.revokedAt == nil && ($0.plan == .gold || $0.plan == .platinum) }
        let qualifiedOwners = Set(qualifications.compactMap(\.ownerId))
        let goldOwners = Set(qualifications.filter { $0.plan == .gold }.compactMap(\.ownerId))

        return try await stores.stores(in: festivalId)
            .filter { qualifiedOwners.contains($0.ownerId) }
            .filter { $0.moderationStatus == .approved }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map { PublicStore(store: $0, hideImages: $0.ownerPaused || goldOwners.contains($0.ownerId)) }
    }

    private func advertiserId(_ user: UserRole) async throws -> String {
        let effectiveUser: UserRole
        if case let .district(districtId) = user {
            effectiveUser = districtRoleOrGuest(user, district: try await districts.get(id: districtId))
        } else {
            effectiveUser = user
        }
        switch effectiveUser {
        case let .advertiser(id) where !id.isEmpty:
            return id
        case .guest:
            throw Error.unauthorized("広告主としてログインしてください。")
        default:
            throw Error.forbidden("広告主としてログインしてください。")
        }
    }

    private func validate(
        name: String, address: String?, businessHours: String, description: String?, coordinate: Coordinate?
    ) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = address?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hours = businessHours.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 120,
            address.map({ !$0.isEmpty && $0.count <= 300 }) ?? true,
            hours.count <= 300,
            (description?.count ?? 0) <= 2_000,
            coordinate.map({ (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude) }) ?? true
        else {
            throw Error.badRequest("店舗情報が不正です。")
        }
    }

    private func trimmedOptional(_ value: String?) -> String? {
        guard let value else { return nil }
        let result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

}
