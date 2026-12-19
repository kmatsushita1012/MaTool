import ComposableArchitecture
import Shared
import Testing
@testable import iOSApp

struct SponsorshipCreditsFeatureTests {
    @Test("一覧の画面状態は共有AppStateの祭典・年度・協賛者を参照する")
    func stateReflectsSharedFestivalCredits() {
        let credit = PublicSponsorshipCredit(id: "credit", name: "協賛者", plan: .platinum)
        var appStateValue = AppStateFixture.state()
        appStateValue.festivalState.sponsorshipCredits = [credit]
        appStateValue.festivalState.sponsorshipCreditsStatus = .loaded
        let appState = Shared<AppState?>(value: appStateValue)
        let state = SponsorshipCreditsFeature.State(appState: appState)

        #expect(state.festivalName == "Festival")
        #expect(state.editionYear == 2026)
        #expect(state.credits == [credit])
        #expect(state.status == .loaded)

        appState.withLock { current in
            current?.festivalState.edition = Edition(id: "edition-2027", festivalId: "festival", year: 2027)
            current?.festivalState.sponsorshipCredits = []
            current?.festivalState.sponsorshipCreditsStatus = .loading
        }

        #expect(state.editionYear == 2027)
        #expect(state.credits.isEmpty)
        #expect(state.status == .loading)
    }
}
