import SwiftUI
import SmithCore

/// A moment after signing in, while Smith hears back from Chronicles.
struct CheckingView: View {
    var body: some View {
        ZStack {
            NightBackground()
            ProgressView().controlSize(.large).tint(Theme.linkCyan)
        }
        .environment(\.colorScheme, .dark)
    }
}
