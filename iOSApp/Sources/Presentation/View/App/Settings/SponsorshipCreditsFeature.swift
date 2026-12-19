import ComposableArchitecture
import Shared

@Reducer
struct SponsorshipCreditsFeature {
    @ObservableState
    struct State: Equatable {
        @Shared var appState: AppState?

        var festivalName: String? { appState?.festivalState.festival.name }
        var editionYear: Int? { appState?.festivalState.edition?.year }
        var credits: [PublicSponsorshipCredit] { appState?.festivalState.sponsorshipCredits ?? [] }
        var status: SponsorshipCreditsStatus { appState?.festivalState.sponsorshipCreditsStatus ?? .idle }

        init(appState: Shared<AppState?>) {
            self._appState = appState
        }
    }

    enum Action: Equatable {
        case appeared
        case retryTapped
    }

    var body: some ReducerOf<Self> {
        Reduce { _, _ in .none }
    }
}
