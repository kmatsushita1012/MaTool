import Foundation
import Dependencies
import Shared

struct UserDefaltsManager: Sendable {
    enum Key: String {
        case sponsorshipPurchaseDrafts = "sponsorshipPurchaseDrafts"
        case sponsorshipCreditsCache = "sponsorshipCreditsCache"
        case sponsorshipCreditsLatestEdition = "sponsorshipCreditsLatestEdition"
        case defaultFestivalId = "region"
        case defaultDistrictId = "district"
        case hasRequestedAlwaysLocationPermission = "hasRequestedAlwaysLocationPermission"
        #if DEBUG
            case debugAPIEnvironment = "debugAPIEnvironment"
            case debugAPICustomStage = "debugAPICustomStage"
        #endif
    }
    let defaults: UserDefaults

    init(defaults: UserDefaults? = nil) {
        if let defaults {
            self.defaults = defaults
        } else if let defaults = UserDefaults(suiteName: "matool") {
            self.defaults = defaults
        } else {
            fatalError("UserDefaults suite 'matool' could not be created")
        }
    }
}

struct SponsorshipCreditsCache: Codable, Equatable, Sendable {
    let festivalId: Festival.ID
    let editionId: Edition.ID
    let credits: [PublicSponsorshipCredit]

    init(_ response: SponsorshipCreditsResponse) {
        festivalId = response.festivalId
        editionId = response.editionId
        credits = response.credits
    }
}

protocol UserDefalutsManagerProtocol: Sendable {
    func loadSponsorshipPurchaseDrafts() throws -> [SponsorshipPurchaseDraft]
    func saveSponsorshipPurchaseDrafts(_ value: [SponsorshipPurchaseDraft]) throws
    func loadSponsorshipCreditsCache(festivalId: Festival.ID) throws -> SponsorshipCreditsCache?
    func saveSponsorshipCreditsCache(_ value: SponsorshipCreditsCache) throws
    func deleteSponsorshipCreditsCache(festivalId: Festival.ID, editionId: Edition.ID)
    var defaultFestivalId: String? { get }
    var defaultDistrictId: String? { get }
    var hasRequestedAlwaysLocationPermission: Bool { get }
    #if DEBUG
        var debugAPIEnvironment: DebugAPIEnvironment? { get }
        var debugAPICustomStage: String? { get }
    #endif
    func saveDefaultFestivalId(_ value: String?)
    func saveDefaultDistrictId(_ value: String?)
    func saveHasRequestedAlwaysLocationPermission(_ value: Bool)
    #if DEBUG
        func saveDebugAPIEnvironment(_ value: DebugAPIEnvironment?)
        func saveDebugAPICustomStage(_ value: String?)
    #endif
}

extension UserDefaltsManager: UserDefalutsManagerProtocol {
    func loadSponsorshipPurchaseDrafts() throws -> [SponsorshipPurchaseDraft] {
        guard let data = defaults.data(forKey: Key.sponsorshipPurchaseDrafts.rawValue) else { return [] }
        return try JSONDecoder().decode([SponsorshipPurchaseDraft].self, from: data)
    }
    func saveSponsorshipPurchaseDrafts(_ value: [SponsorshipPurchaseDraft]) throws {
        defaults.set(try JSONEncoder().encode(value), forKey: Key.sponsorshipPurchaseDrafts.rawValue)
    }
    func loadSponsorshipCreditsCache(festivalId: Festival.ID) throws -> SponsorshipCreditsCache? {
        guard let editionId = defaults.string(forKey: sponsorshipCreditsLatestEditionKey(festivalId: festivalId))
        else { return nil }
        let key = sponsorshipCreditsCacheKey(festivalId: festivalId, editionId: editionId)
        guard let data = defaults.data(forKey: key) else { return nil }
        return try JSONDecoder().decode(SponsorshipCreditsCache.self, from: data)
    }
    func saveSponsorshipCreditsCache(_ value: SponsorshipCreditsCache) throws {
        defaults.set(
            try JSONEncoder().encode(value),
            forKey: sponsorshipCreditsCacheKey(festivalId: value.festivalId, editionId: value.editionId)
        )
        defaults.set(
            value.editionId,
            forKey: sponsorshipCreditsLatestEditionKey(festivalId: value.festivalId)
        )
    }
    func deleteSponsorshipCreditsCache(festivalId: Festival.ID, editionId: Edition.ID) {
        defaults.removeObject(forKey: sponsorshipCreditsCacheKey(festivalId: festivalId, editionId: editionId))
        let latestEditionKey = sponsorshipCreditsLatestEditionKey(festivalId: festivalId)
        if defaults.string(forKey: latestEditionKey) == editionId {
            defaults.removeObject(forKey: latestEditionKey)
        }
    }
    var defaultFestivalId: String? {
        defaults.string(forKey: Key.defaultFestivalId.rawValue)
    }

    var defaultDistrictId: String? {
        defaults.string(forKey: Key.defaultDistrictId.rawValue)
    }

    var hasRequestedAlwaysLocationPermission: Bool {
        defaults.bool(forKey: Key.hasRequestedAlwaysLocationPermission.rawValue)
    }

    #if DEBUG
        var debugAPIEnvironment: DebugAPIEnvironment? {
            defaults.string(forKey: Key.debugAPIEnvironment.rawValue)
                .flatMap(DebugAPIEnvironment.init(rawValue:))
        }

        var debugAPICustomStage: String? {
            defaults.string(forKey: Key.debugAPICustomStage.rawValue)
        }
    #endif

    func saveDefaultFestivalId(_ value: String?) {
        defaults.set(value, forKey: Key.defaultFestivalId.rawValue)
    }

    func saveDefaultDistrictId(_ value: String?) {
        defaults.set(value, forKey: Key.defaultDistrictId.rawValue)
    }

    func saveHasRequestedAlwaysLocationPermission(_ value: Bool) {
        defaults.set(value, forKey: Key.hasRequestedAlwaysLocationPermission.rawValue)
    }

    #if DEBUG
        func saveDebugAPIEnvironment(_ value: DebugAPIEnvironment?) {
            defaults.set(value?.rawValue, forKey: Key.debugAPIEnvironment.rawValue)
        }

        func saveDebugAPICustomStage(_ value: String?) {
            defaults.set(value, forKey: Key.debugAPICustomStage.rawValue)
        }
    #endif
}

private func sponsorshipCreditsCacheKey(festivalId: Festival.ID, editionId: Edition.ID) -> String {
    "\(UserDefaltsManager.Key.sponsorshipCreditsCache.rawValue).\(festivalId).\(editionId)"
}

private func sponsorshipCreditsLatestEditionKey(festivalId: Festival.ID) -> String {
    "\(UserDefaltsManager.Key.sponsorshipCreditsLatestEdition.rawValue).\(festivalId)"
}

enum UserDefaltsManagerKey: DependencyKey {
    static let liveValue: UserDefalutsManagerProtocol = UserDefaltsManager()
}

extension UserDefaults: @retroactive @unchecked Sendable {}
