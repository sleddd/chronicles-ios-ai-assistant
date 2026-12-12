import SwiftUI

/// Three dots in a slow wave: the companion is thinking. Still when motion is reduced.
struct ThinkingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var began = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: reduceMotion)) { timeline in
            let elapsed = timeline.date.timeIntervalSince(began)
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { dotIndex in
                    // Each dot a third of a beat behind the one before
                    let wave = reduceMotion ? 0.5 : (sin(elapsed * 4.2 - Double(dotIndex) * 0.9) + 1) / 2
                    Circle().fill(Theme.teal.opacity(0.35 + 0.65 * wave))
                        .frame(width: 5, height: 5)
                        .offset(y: -2.5 * wave)
                }
            }
        }
        .onAppear { began = Date() }
        .accessibilityLabel("Thinking")
    }
}
