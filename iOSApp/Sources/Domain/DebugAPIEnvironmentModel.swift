import Foundation

#if DEBUG
    enum DebugAPIEnvironment: String, CaseIterable, Identifiable, Sendable {
        case prod
        case dev
        case custom

        var id: String { rawValue }
    }
#endif
