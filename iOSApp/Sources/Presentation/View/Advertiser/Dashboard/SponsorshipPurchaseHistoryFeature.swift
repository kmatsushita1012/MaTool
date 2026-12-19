import ComposableArchitecture
import Shared

@Reducer
struct SponsorshipPurchaseHistoryFeature {
    @ObservableState
    struct State: Equatable {
        let festivals: [Festival]
        let editions: [Edition]
        var history: [PurchaseHistoryItem]
        var isLoading: Bool
        var hasLoaded: Bool
        var errorMessage: String?

        init(
            festivals: [Festival],
            editions: [Edition],
            history: [PurchaseHistoryItem] = [],
            isLoading: Bool = false,
            hasLoaded: Bool = false,
            errorMessage: String? = nil
        ) {
            self.festivals = festivals
            self.editions = editions
            self.history = history
            self.isLoading = isLoading
            self.hasLoaded = hasLoaded
            self.errorMessage = errorMessage
        }
    }

    enum Action: Equatable {
        case onAppear
        case retryTapped
        case historyReceived(AppResult<[PurchaseHistoryItem]>)
    }

    @Dependency(\.sponsorshipUsecase) private var sponsorshipUsecase

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .onAppear:
                guard !state.isLoading, !state.hasLoaded else { return .none }
                state.isLoading = true
                state.errorMessage = nil
                return loadHistory()

            case .retryTapped:
                guard !state.isLoading else { return .none }
                state.isLoading = true
                state.errorMessage = nil
                return loadHistory()

            case .historyReceived(.success(let history)):
                state.isLoading = false
                state.hasLoaded = true
                state.errorMessage = nil
                state.history = history.sorted { $0.purchasedAt > $1.purchasedAt }
                return .none

            case .historyReceived(.failure(let error)):
                state.isLoading = false
                state.hasLoaded = false
                state.errorMessage = error.message
                return .none
            }
        }
    }

    private func loadHistory() -> Effect<Action> {
        .run { [sponsorshipUsecase] send in
            do {
                await send(.historyReceived(.success(try await sponsorshipUsecase.loadAdvertiserPurchases())))
            } catch {
                await send(.historyReceived(.failure(error.asAppError)))
            }
        }
    }
}
