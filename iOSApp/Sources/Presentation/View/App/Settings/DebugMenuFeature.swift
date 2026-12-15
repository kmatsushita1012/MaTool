#if DEBUG
    import ComposableArchitecture
    import Dependencies

    @Reducer
    struct DebugMenuFeature {
        @ObservableState
        struct State: Equatable {
            var apiEnvironment: DebugAPIEnvironment
            var customStage: String

            init() {
                @Dependency(\.debugAPISettingsUseCase) var debugAPISettingsUseCase
                self.apiEnvironment = debugAPISettingsUseCase.debugAPIEnvironment() ?? .dev
                self.customStage = debugAPISettingsUseCase.debugAPICustomStage() ?? ""
            }
        }

        @CasePathable
        enum Action: Equatable, BindableAction {
            case binding(BindingAction<State>)
            case closeTapped
        }

        @Dependency(\.debugAPISettingsUseCase) private var debugAPISettingsUseCase
        @Dependency(\.dismiss) private var dismiss

        var body: some ReducerOf<Self> {
            BindingReducer()
            Reduce { state, action in
                switch action {
                case .binding(\.apiEnvironment):
                    debugAPISettingsUseCase.saveDebugAPIEnvironment(state.apiEnvironment)
                    return .none
                case .binding(\.customStage):
                    debugAPISettingsUseCase.saveDebugAPICustomStage(state.customStage)
                    return .none
                case .binding:
                    return .none
                case .closeTapped:
                    return .dismiss
                }
            }
        }
    }
#endif
