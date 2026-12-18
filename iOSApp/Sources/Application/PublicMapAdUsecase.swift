//
//  PublicMapAdUsecase.swift
//  MaTool
//
//  Created by Codex on 2026/06/30.
//

import Dependencies
import Shared

enum PublicMapAdUsecaseKey: DependencyKey {
    static let liveValue: any PublicMapAdUsecaseProtocol = PublicMapAdUsecase()
}

extension DependencyValues {
    var publicMapAdUsecase: any PublicMapAdUsecaseProtocol {
        get { self[PublicMapAdUsecaseKey.self] }
        set { self[PublicMapAdUsecaseKey.self] = newValue }
    }
}

protocol PublicMapAdUsecaseProtocol: Sendable {
    func prepareSession(isAdSuppressed: @escaping @Sendable () -> Bool) async
    func handleDistrictSelectionResult(
        userRole: UserRole,
        districtId: District.ID,
        hasDisplayableContent: Bool,
        isAdSuppressed: @escaping @Sendable () -> Bool
    ) async
}

struct PublicMapAdCounter: Equatable, Sendable {
    var districtSelectionCount: Int = 0
}

struct PublicMapAdDecision: Equatable, Sendable {
    let counter: PublicMapAdCounter
    let shouldShowInterstitial: Bool
}

enum PublicMapAdPolicy {
    static func evaluate(
        userRole: UserRole,
        targetDistrictId: District.ID,
        defaultDistrictId: District.ID?,
        counter: PublicMapAdCounter
    ) -> PublicMapAdDecision {
        guard case .headquarter = userRole else {
            let excludedDistrictIds = excludedDistrictIds(userRole: userRole, defaultDistrictId: defaultDistrictId)
            guard !excludedDistrictIds.contains(targetDistrictId) else {
                return .init(counter: counter, shouldShowInterstitial: false)
            }

            let nextCount = counter.districtSelectionCount + 1
            let requiresGrace = excludedDistrictIds.isEmpty
            let isWithinGrace = requiresGrace && nextCount <= 5
            let shouldShow = !isWithinGrace && nextCount.isMultiple(of: 3)
            return .init(
                counter: .init(districtSelectionCount: nextCount),
                shouldShowInterstitial: shouldShow
            )
        }

        return .init(counter: counter, shouldShowInterstitial: false)
    }

    private static func excludedDistrictIds(
        userRole: UserRole,
        defaultDistrictId: District.ID?
    ) -> Set<District.ID> {
        var ids = Set<District.ID>()
        if let defaultDistrictId {
            ids.insert(defaultDistrictId)
        }
        if case .district(let districtId) = userRole {
            ids.insert(districtId)
        }
        return ids
    }
}

actor PublicMapAdUsecase: PublicMapAdUsecaseProtocol {
    private var counter = PublicMapAdCounter()

    @Dependency(UserDefaltsManagerKey.self) var userDefaults
    @Dependency(\.adManager) var adManager

    func prepareSession(isAdSuppressed: @escaping @Sendable () -> Bool) async {
        counter = .init()
        guard !isAdSuppressed() else { return }
        await adManager.configureIfNeeded()
        guard !isAdSuppressed() else { return }
        await adManager.preloadInterstitial(for: .publicMapInterstitial)
    }

    func handleDistrictSelectionResult(
        userRole: UserRole,
        districtId: District.ID,
        hasDisplayableContent: Bool,
        isAdSuppressed: @escaping @Sendable () -> Bool
    ) async {
        guard !isAdSuppressed() else { return }
        guard hasDisplayableContent else {
            guard !isAdSuppressed() else { return }
            await adManager.preloadInterstitial(for: .publicMapInterstitial)
            return
        }
        await evaluateAndMaybePresent(
            userRole: userRole,
            districtId: districtId,
            isAdSuppressed: isAdSuppressed
        )
    }

    private func evaluateAndMaybePresent(
        userRole: UserRole,
        districtId: District.ID,
        isAdSuppressed: @escaping @Sendable () -> Bool
    ) async {
        let decision = PublicMapAdPolicy.evaluate(
            userRole: userRole,
            targetDistrictId: districtId,
            defaultDistrictId: userDefaults.defaultDistrictId,
            counter: counter
        )
        if decision.shouldShowInterstitial {
            guard !isAdSuppressed() else { return }
            counter = decision.counter
            await adManager.presentInterstitial(for: .publicMapInterstitial)
        } else {
            guard !isAdSuppressed() else { return }
            counter = decision.counter
            await adManager.preloadInterstitial(for: .publicMapInterstitial)
        }
    }
}
