import ComposableArchitecture
import Dependencies
import SwiftUI

public struct RootSceneView: View {
    @State private var store: StoreOf<RootFeature>
    @State private var infoSheetDetent: PresentationDetent = .large
    @Environment(\.scenePhase) private var scenePhase
    @Dependency(\.values.isLiquidGlassEnabled) private var isLiquidGlassEnabled

    private var errorStatusBinding: Binding<StatusCheckResult?> {
        Binding(
            get: { store.errorStatus },
            set: { _ in store.send(.statusDismissed) }
        )
    }

    private var normalStatusBinding: Binding<StatusCheckResult?> {
        Binding(
            get: { store.normalStatus },
            set: { _ in store.send(.statusDismissed) }
        )
    }

    public init() {
        isPerceptionCheckingEnabled = false
        self._store = State(
            initialValue: Store(initialState: RootFeature.State()) {
                RootFeature()
            })
    }

    public var body: some View {
        Group {
            switch store.scene {
            case .map:
                if let mapStore = store.scope(state: \.map, action: \.map) {
                    NavigationStack {
                        PublicMapView(
                            store: mapStore,
                            isNavigationDisabled: store.isDestinationLoading
                                || store.isIntroductionLoading
                                || store.isEmergencySignOutLoading
                        )
                        .navigationDestination(
                            item: $store.scope(
                                state: \.destination?.settings,
                                action: \.destination.settings
                            )
                        ) { settingsStore in
                            SettingsView(store: settingsStore)
                        }
                        .navigationDestination(
                            item: $store.scope(
                                state: \.destination?.adminDistrict,
                                action: \.destination.adminDistrict
                            )
                        ) { adminStore in
                            DistrictDashboardView(store: adminStore)
                        }
                        .navigationDestination(
                            item: $store.scope(
                                state: \.destination?.adminFestival,
                                action: \.destination.adminFestival
                            )
                        ) { adminStore in
                            FestivalDashboardView(store: adminStore)
                        }
                        .navigationDestination(
                            item: $store.scope(
                                state: \.destination?.advertiserDashboard,
                                action: \.destination.advertiserDashboard
                            )
                        ) { advertiserStore in
                            AdvertiserDashboardScreen(store: advertiserStore)
                        }
                    }
                    .sheet(
                        item: $store.scope(
                            state: \.sheet,
                            action: \.sheet
                        ),
                        onDismiss: {
                            infoSheetDetent = .large
                        }
                    ) { sheetStore in
                        let introductionSheet = NavigationStack {
                            switch sheetStore.case {
                            case .festival(let infoStore):
                                FestivalInfoView(
                                    store: infoStore,
                                    isSheetRoot: true,
                                    showsCurrentLocationButton: false,
                                    onCurrentLocationTapped: { store.send(.currentLocationTapped) },
                                    onRouteTapped: { store.send(.routeTapped($0)) }
                                )
                            case .district(let districtStore):
                                DistrictIntroductionRootView(
                                    store: districtStore,
                                    onCurrentLocationTapped: { store.send(.currentLocationTapped) },
                                    onRouteTapped: { store.send(.routeTapped($0)) }
                                )
                            }
                        }
                        .presentationDetents([.medium, .large], selection: $infoSheetDetent)
                        .presentationDragIndicator(.visible)

                        if #available(iOS 27.0, *) {
                            introductionSheet
                                .presentationPlacement(.trailing)
                                .presentationSizing(.form)
                        } else {
                            introductionSheet
                        }
                    }
                } else {
                    LoadingView()
                }
            case .onboarding:
                if let onboardingStore = store.scope(state: \.onboarding, action: \.onboarding) {
                    #if DEBUG
                        NavigationStack {
                            OnboardingView(store: onboardingStore)
                        }
                        .preferredColorScheme(.light)
                    #else
                        OnboardingView(store: onboardingStore)
                            .preferredColorScheme(.light)
                    #endif
                } else {
                    LoadingView()
                }
            case .loading:
                LoadingView()
                    .preferredColorScheme(.light)
            case .error(let message):
                errorView(message)
            }
        }
        .modifier(AppScrollEdgeEffectModifier(isEnabled: isLiquidGlassEnabled))
        .sheet(item: normalStatusBinding) { status in
            AppStatusModal(status)
        }
        .fullScreenCover(item: errorStatusBinding) { status in
            AppStatusModal(status, canDismiss: false)
        }
        .alert($store.scope(state: \.alert, action: \.alert))
        .environment(\.isLiquidGlassDisabled, !isLiquidGlassEnabled)
        .task {
            store.send(.launch)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.send(.sceneBecameActive)
            }
        }
        .onChange(of: store.sponsorshipEntitlementContext) { _, _ in
            store.send(.refreshSponsorshipEntitlement)
        }
    }

    @ViewBuilder
    private func errorView(_ message: String) -> some View {
        VStack {
            Spacer()
            Text("申し訳ございません。システムエラーにより停止しています。\n\(message)")
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Spacer()
        }
    }
}

private struct AppScrollEdgeEffectModifier: ViewModifier {
    let isEnabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled, #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}

let spanDelta: Double = 0.005
