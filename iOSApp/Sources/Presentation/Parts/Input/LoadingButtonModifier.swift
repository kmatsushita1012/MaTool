import SwiftUI

extension View {
    @ViewBuilder
    func loadingIndicator(isLoading: Bool) -> some View {
        if isLoading {
            disabled(true)
                .overlay {
                    ProgressView()
                        .controlSize(.small)
                }
        } else {
            disabled(false)
        }
    }
}
