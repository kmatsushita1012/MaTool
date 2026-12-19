import ComposableArchitecture
import Shared

struct AdvertiserSponsorshipCompletion: Equatable {
    enum OperationResult: Equatable {
        case purchase(Festival.ID, SponsorshipPurchaseOutcome)
        case restore(SponsorshipRestoreOutcome)
    }

    let result: OperationResult

    var didChangeSponsorship: Bool {
        switch result {
        case .purchase(_, .completed), .purchase(_, .alreadyClaimed), .purchase(_, .revoked):
            true
        case .purchase, .restore(.cancelled):
            false
        case .restore(.restored(let results)):
            results.contains { result in
                switch result {
                case .claimed, .alreadyClaimed, .revoked: true
                case .requiresInput, .failed, .ignored: false
                }
            }
        }
    }

    func refreshesEntitlement(for context: SponsorshipEntitlementContext) -> Bool {
        switch result {
        case .purchase(let festivalId, let outcome):
            guard festivalId == context.festivalId else { return false }
            switch outcome {
            case .completed(let result): return result.sponsorship?.editionId == context.editionId
            case .alreadyClaimed(let lookup):
                return lookup.festivalId == context.festivalId && lookup.editionId == context.editionId
            case .revoked: return true
            default: return false
            }
        case .restore(.restored(let results)):
            return results.contains { result in
                switch result {
                case .claimed(let purchase): return purchase.sponsorship?.editionId == context.editionId
                case .alreadyClaimed(let lookup):
                    return lookup.festivalId == context.festivalId && lookup.editionId == context.editionId
                case .revoked: return true
                default: return false
                }
            }
        case .restore(.cancelled):
            return false
        }
    }
}

@Reducer
struct AdvertiserSponsorshipFeature {
    @ObservableState
    struct State: Equatable {
        @Shared var appState: AppState?
        @Shared var productCatalog: SponsorshipProductCatalog
        let festivals: [Festival]
        let userRole: UserRole
        var editions: [Edition]
        let storeCounts: [Festival.ID: Int]
        let hasLoadedStores: Bool
        var sponsorships: [AdvertiserSponsorship]
        var purchaseHistory: [PurchaseHistoryItem]
        var hasConfirmedSponsorships: Bool
        var selectedFestivalId: Festival.ID?
        var selectedPlan: SponsorshipPlan = .gold
        var selectedMode: SponsorshipPurchaseMode = .single
        var name = ""
        var availability: SponsorshipAvailabilityResponse?
        var availabilityErrorMessage: String?
        var isAvailabilityLoading = false
        var activeAnnualContracts: [SponsorshipAnnualContractSnapshot]?
        var annualContractErrorMessage: String?
        var isAnnualContractLoading = false
        var isSponsorshipsLoading = false
        var sponsorshipsErrorMessage: String?
        var isPurchasing = false
        var isRestoring = false
        var isRecovering = false
        var recoveryTransactionId: String?
        var recoveryRequiresInput = false
        @Presents var alert: AlertFeature.State?

        init(
            festivals: [Festival],
            initialFestivalId: Festival.ID?,
            userRole: UserRole,
            appState: Shared<AppState?>,
            productCatalog: Shared<SponsorshipProductCatalog>,
            sponsorships: [AdvertiserSponsorship] = [],
            editions: [Edition] = [],
            purchaseHistory: [PurchaseHistoryItem] = [],
            storeCounts: [Festival.ID: Int] = [:],
            hasConfirmedSponsorships: Bool = false,
            hasLoadedStores: Bool = false
        ) {
            self._appState = appState
            self._productCatalog = productCatalog
            self.festivals = festivals
            self.userRole = userRole
            self.editions = editions
            self.purchaseHistory = purchaseHistory
            self.storeCounts = storeCounts
            self.hasLoadedStores = hasLoadedStores
            self.sponsorships = sponsorships
            self.hasConfirmedSponsorships = hasConfirmedSponsorships
            self.selectedFestivalId =
                festivals.contains(where: { $0.id == initialFestivalId })
                ? initialFestivalId
                : festivals.first?.id
        }

        var selectedFestival: Festival? {
            festivals.first { $0.id == selectedFestivalId }
        }

        var selectedEdition: Edition? {
            guard let availability, !availability.editionId.isEmpty else { return nil }
            return editions.first { $0.id == availability.editionId }
                ?? appState.flatMap { state in
                    guard state.festivalState.festival.id == selectedFestivalId else { return nil }
                    return state.festivalState.edition.flatMap { $0.id == availability.editionId ? $0 : nil }
                }
        }

        var activeSponsorship: AdvertiserSponsorship? {
            guard let selectedFestivalId else { return nil }
            return sponsorships.first { $0.festivalId == selectedFestivalId }
        }

        var currentProduct: SponsorshipProduct? {
            productCatalog.product(plan: selectedPlan, mode: selectedMode)
        }

        var canSelectAnnualPurchaseMode: Bool {
            canSelectAnnualMode(for: selectedPlan)
        }

        var annualContractMessage: String? {
            if isAnnualContractLoading { return "年額契約を確認しています。" }
            if let annualContractErrorMessage {
                return "年額契約を確認できません。\(annualContractErrorMessage) 年額を選ぶには再試行してください。"
            }
            guard let activeAnnualContracts,
                let contract = activeAnnualContracts.first(where: { $0.productID == annualProductID(for: selectedPlan) }
                )
            else { return nil }
            if contract.festivalId == selectedFestivalId {
                return "この祭典では同じプランの年額契約が有効です。"
            }
            if contract.festivalId == nil {
                return "既存の年額契約の祭典を確認できません。当年度購入を選んでください。"
            }
            return "同じプランの年額契約が別の祭典で有効です。当年度購入を選んでください。"
        }

        var canPurchaseSelectedProduct: Bool {
            guard case .advertiser = userRole,
                !isPurchasing, !isRestoring, !isRecovering,
                hasConfirmedSponsorships, selectedFestivalId != nil,
                activeSponsorship == nil, currentProduct != nil,
                !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return false }
            guard !isAvailabilityLoading,
                availabilityErrorMessage == nil,
                let availability,
                !availability.editionId.isEmpty,
                selectedEdition != nil
            else { return false }
            if activeAnnualContracts?.contains(where: {
                $0.productID == annualProductID(for: selectedPlan) && $0.festivalId == selectedFestivalId
            }) == true {
                return false
            }
            if selectedMode == .annual && !canSelectAnnualPurchaseMode { return false }
            if selectedPlan == .platinum {
                return availability.platinumCount < 20
            }
            return selectedPlan == .gold
        }

        func canSelectAnnualMode(for plan: SponsorshipPlan) -> Bool {
            guard !isAnnualContractLoading, annualContractErrorMessage == nil,
                let activeAnnualContracts
            else { return false }
            return !activeAnnualContracts.contains { $0.productID == annualProductID(for: plan) }
        }

        private func annualProductID(for plan: SponsorshipPlan) -> String {
            switch plan {
            case .silver: SponsorshipProductID.silverAnnual.rawValue
            case .gold: SponsorshipProductID.goldAnnual.rawValue
            case .platinum: SponsorshipProductID.platinumAnnual.rawValue
            }
        }

        var purchaseModeForActiveSponsorship: SponsorshipPurchaseMode? {
            guard let sponsorship = activeSponsorship else { return nil }
            return purchaseHistory.first {
                $0.festivalId == sponsorship.festivalId
                    && $0.editionId == sponsorship.sponsorship.editionId
                    && $0.plan == sponsorship.sponsorship.plan
            }.flatMap { SponsorshipProductID(rawValue: $0.productId)?.purchaseMode }
        }
    }

    enum Action: Equatable {
        case onAppear
        case festivalSelected(Festival.ID)
        case planSelected(SponsorshipPlan)
        case modeSelected(SponsorshipPurchaseMode)
        case nameChanged(String)
        case availabilityReceived(Festival.ID, AppResult<SponsorshipAvailabilityResponse>)
        case retryAvailabilityTapped
        case annualContractsReceived(AppResult<[SponsorshipAnnualContractSnapshot]>)
        case retryAnnualContractsTapped
        case retryProductsTapped
        case productsReceived(AppResult<[SponsorshipProduct]>)
        case sponsorshipsReceived(AppResult<[AdvertiserSponsorship]>)
        case retrySponsorshipsTapped
        case purchaseTapped
        case purchaseReceived(AppResult<AdvertiserSponsorshipCompletion>)
        case restoreTapped
        case restoreReceived(AppResult<AdvertiserSponsorshipCompletion>)
        case recoverTapped
        case recoverReceived(AppResult<AdvertiserSponsorshipCompletion>)
        case alert(PresentationAction<AlertFeature.Action>)
    }

    @Dependency(\.sponsorshipUsecase) private var sponsorshipUsecase

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                var effects: [Effect<Action>] = []
                if !state.hasConfirmedSponsorships && !state.isSponsorshipsLoading {
                    state.isSponsorshipsLoading = true
                    effects.append(loadSponsorships())
                }
                if let festivalId = state.selectedFestivalId, !state.isAvailabilityLoading {
                    state.isAvailabilityLoading = true
                    effects.append(loadAvailability(festivalId: festivalId))
                }
                if state.activeAnnualContracts == nil, !state.isAnnualContractLoading {
                    state.isAnnualContractLoading = true
                    effects.append(loadAnnualContracts())
                }
                return .merge(effects)

            case .festivalSelected(let festivalId):
                guard state.festivals.contains(where: { $0.id == festivalId }), !isBusy(state) else {
                    return .none
                }
                state.selectedFestivalId = festivalId
                state.availability = nil
                state.availabilityErrorMessage = nil
                guard case .advertiser = state.userRole else { return .none }
                state.isAvailabilityLoading = true
                return loadAvailability(festivalId: festivalId)

            case .planSelected(let plan):
                guard !isBusy(state), plan == .gold || plan == .platinum else { return .none }
                state.selectedPlan = plan
                if state.selectedMode == .annual, !state.canSelectAnnualMode(for: plan) {
                    state.selectedMode = .single
                }
                return .none

            case .modeSelected(let mode):
                guard !isBusy(state) else { return .none }
                guard mode != .annual || state.canSelectAnnualPurchaseMode else { return .none }
                state.selectedMode = mode
                return .none

            case .nameChanged(let name):
                state.name = name
                return .none

            case .availabilityReceived(let festivalId, .success(let availability)):
                guard state.selectedFestivalId == festivalId else { return .none }
                state.isAvailabilityLoading = false
                state.availability = availability
                state.availabilityErrorMessage = nil
                return .none

            case .availabilityReceived(let festivalId, .failure(let error)):
                guard state.selectedFestivalId == festivalId else { return .none }
                state.isAvailabilityLoading = false
                state.availability = nil
                state.availabilityErrorMessage = error.message
                return .none

            case .retryAvailabilityTapped:
                guard let festivalId = state.selectedFestivalId, !state.isAvailabilityLoading else { return .none }
                state.isAvailabilityLoading = true
                state.availabilityErrorMessage = nil
                return loadAvailability(festivalId: festivalId)

            case .annualContractsReceived(.success(let contracts)):
                state.isAnnualContractLoading = false
                state.annualContractErrorMessage = nil
                state.activeAnnualContracts = contracts
                if state.selectedMode == .annual, !state.canSelectAnnualPurchaseMode {
                    state.selectedMode = .single
                }
                return .none

            case .annualContractsReceived(.failure(let error)):
                state.isAnnualContractLoading = false
                state.annualContractErrorMessage = error.message
                state.activeAnnualContracts = nil
                if state.selectedMode == .annual { state.selectedMode = .single }
                return .none

            case .retryAnnualContractsTapped:
                guard !state.isAnnualContractLoading else { return .none }
                state.isAnnualContractLoading = true
                state.annualContractErrorMessage = nil
                return loadAnnualContracts()

            case .retryProductsTapped:
                guard !state.productCatalog.isLoading else { return .none }
                state.$productCatalog.withLock {
                    $0.hasAttemptedLoad = true
                    $0.isLoading = true
                    $0.errorMessage = nil
                }
                return loadProducts()

            case .productsReceived(.success(let products)):
                state.$productCatalog.withLock {
                    $0.products = products
                    $0.errorMessage = nil
                    $0.isLoading = false
                }
                return .none

            case .productsReceived(.failure(let error)):
                state.$productCatalog.withLock {
                    $0.errorMessage = error.message
                    $0.isLoading = false
                }
                return .none

            case .sponsorshipsReceived(.success(let sponsorships)):
                state.isSponsorshipsLoading = false
                state.hasConfirmedSponsorships = true
                state.sponsorshipsErrorMessage = nil
                state.sponsorships = sponsorships
                return .none

            case .sponsorshipsReceived(.failure(let error)):
                state.isSponsorshipsLoading = false
                state.hasConfirmedSponsorships = false
                state.sponsorshipsErrorMessage = error.message
                state.alert = .error("協賛資格を確認できませんでした。\n\(error.message)")
                return .none

            case .retrySponsorshipsTapped:
                guard !state.isSponsorshipsLoading else { return .none }
                state.isSponsorshipsLoading = true
                state.sponsorshipsErrorMessage = nil
                return loadSponsorships()

            case .purchaseTapped:
                guard state.canPurchaseSelectedProduct, let festivalId = state.selectedFestivalId,
                    let product = state.currentProduct
                else { return .none }
                state.isPurchasing = true
                let name = state.name
                let userRole = state.userRole
                return .run { [sponsorshipUsecase] send in
                    do {
                        let outcome = try await sponsorshipUsecase.purchase(
                            festivalId: festivalId,
                            productId: product.id,
                            name: name,
                            userRole: userRole
                        )
                        await send(.purchaseReceived(.success(.init(result: .purchase(festivalId, outcome)))))
                    } catch {
                        await send(.purchaseReceived(.failure(error.asAppError)))
                    }
                }

            case .purchaseReceived(.success(let completion)):
                state.isPurchasing = false
                switch completion.result {
                case .purchase(_, .completed):
                    state.alert = .success("協賛購入が完了しました。")
                case .purchase(_, .alreadyClaimed):
                    state.alert = .success("この祭典の協賛資格は確認済みです。")
                case .purchase(_, .pending):
                    state.alert = .success("購入の承認を待っています。承認後に購入画面から復元してください。")
                case .purchase(_, .cancelled):
                    break
                case .purchase(_, .recoveryRequired(let transactionId)):
                    state.recoveryTransactionId = transactionId
                    state.recoveryRequiresInput = false
                    state.alert = .error("未確定の購入があります。資格を再確認してから回復してください。")
                case .purchase(_, .requiresInput(let transactionId, _)):
                    state.recoveryTransactionId = transactionId
                    state.recoveryRequiresInput = true
                    state.alert = .error("未確定の購入があります。対象祭典と協賛名を確認して回復してください。")
                case .purchase(_, .revoked):
                    state.alert = .error("購入が取り消されました。協賛資格を更新しています。")
                case .purchase(_, .ignored):
                    state.alert = .error("購入を確認できませんでした。購入履歴から状態を確認してください。")
                case .restore:
                    break
                }
                return .none

            case .purchaseReceived(.failure(let error)):
                state.isPurchasing = false
                state.alert = .error("購入を確定できませんでした。\n\(error.message)")
                return .none

            case .restoreTapped:
                guard !isBusy(state) else { return .none }
                state.isRestoring = true
                let userRole = state.userRole
                return .run { [sponsorshipUsecase] send in
                    do {
                        let outcome = try await sponsorshipUsecase.restorePurchases(userRole: userRole)
                        await send(.restoreReceived(.success(.init(result: .restore(outcome)))))
                    } catch {
                        await send(.restoreReceived(.failure(error.asAppError)))
                    }
                }

            case .restoreReceived(.success(let completion)):
                state.isRestoring = false
                state.recoveryTransactionId = nil
                if case .restore(.restored(let results)) = completion.result,
                    results.contains(where: { if case .failed = $0 { true } else { false } })
                {
                    state.alert = .error("一部の購入を確認できませんでした。通信状態を確認して再試行してください。")
                } else if case .restore(.restored) = completion.result {
                    state.alert = .success("購入情報を同期しました。")
                }
                return .none

            case .restoreReceived(.failure(let error)):
                state.isRestoring = false
                state.alert = .error("購入情報を同期できませんでした。\n\(error.message)")
                return .none

            case .recoverTapped:
                guard !isBusy(state), let transactionId = state.recoveryTransactionId,
                    let festivalId = state.selectedFestivalId,
                    !state.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { return .none }
                state.isRecovering = true
                let name = state.name
                let userRole = state.userRole
                return .run { [sponsorshipUsecase] send in
                    do {
                        let outcome = try await sponsorshipUsecase.recoverPurchase(
                            transactionId: transactionId,
                            festivalId: festivalId,
                            name: name,
                            userRole: userRole
                        )
                        await send(.recoverReceived(.success(.init(result: .purchase(festivalId, outcome)))))
                    } catch {
                        await send(.recoverReceived(.failure(error.asAppError)))
                    }
                }

            case .recoverReceived(.success(let completion)):
                state.isRecovering = false
                if case .purchase(_, .completed) = completion.result {
                    state.recoveryTransactionId = nil
                    state.alert = .success("協賛購入を回復しました。")
                } else {
                    state.alert = .error("購入状態を確定できませんでした。対象の祭典・協賛名を確認してください。")
                }
                return .none

            case .recoverReceived(.failure(let error)):
                state.isRecovering = false
                state.alert = .error("購入を回復できませんでした。\n\(error.message)")
                return .none

            case .alert(.presented(.okTapped)):
                state.alert = nil
                return .none

            case .alert:
                state.alert = nil
                return .none
            }
        }
        .ifLet(\.$alert, action: \.alert)
    }

    private func loadSponsorships() -> Effect<Action> {
        .run { [sponsorshipUsecase] send in
            do {
                await send(.sponsorshipsReceived(.success(try await sponsorshipUsecase.loadAdvertiserSponsorships())))
            } catch {
                await send(.sponsorshipsReceived(.failure(error.asAppError)))
            }
        }
    }

    private func loadAvailability(festivalId: Festival.ID) -> Effect<Action> {
        .run { [sponsorshipUsecase] send in
            do {
                await send(
                    .availabilityReceived(
                        festivalId,
                        .success(try await sponsorshipUsecase.loadAvailability(festivalId: festivalId))
                    ))
            } catch {
                await send(.availabilityReceived(festivalId, .failure(error.asAppError)))
            }
        }
    }

    private func loadAnnualContracts() -> Effect<Action> {
        .run { [sponsorshipUsecase] send in
            do {
                await send(.annualContractsReceived(.success(try await sponsorshipUsecase.loadActiveAnnualContracts())))
            } catch {
                await send(.annualContractsReceived(.failure(error.asAppError)))
            }
        }
    }

    private func loadProducts() -> Effect<Action> {
        .run { [sponsorshipUsecase] send in
            do {
                await send(.productsReceived(.success(try await sponsorshipUsecase.loadProducts())))
            } catch {
                await send(.productsReceived(.failure(error.asAppError)))
            }
        }
    }

    private func isBusy(_ state: State) -> Bool {
        state.isPurchasing || state.isRestoring || state.isRecovering
    }

}
