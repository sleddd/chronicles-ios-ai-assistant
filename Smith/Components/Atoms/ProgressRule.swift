import SwiftUI

/// A thin bar showing how far along something is (0 to 1).
struct ProgressRule: View {
    let fraction: Double
    var tint: Color = Theme.accent

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.surfaceRaised)
                Capsule().fill(tint).frame(width: proxy.size.width * max(0.04, min(1, fraction)))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}
