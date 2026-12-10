import SwiftUI
import SmithCore

/// Near-black with soft colour glows that drift slowly behind everything.
struct GlowBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Still while Smith is off screen, and when the device asks for less motion
        let resting = reduceMotion || !SceneActivity.shared.isVisible
        TimelineView(.animation(minimumInterval: 1 / 20, paused: resting)) { timeline in
            let elapsed = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            let topDrift = Float(sin(elapsed / 7) * 0.12), sideDrift = Float(cos(elapsed / 9) * 0.12), centerDrift = Float(sin(elapsed / 11) * 0.1)
            // Teal on the left, magenta on the right, violet above
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5 + topDrift, 0], [1, 0],
                [0, 0.5 + sideDrift], [0.5 + centerDrift, 0.45 + topDrift], [1, 0.5 - sideDrift],
                [0, 1], [0.5 - centerDrift, 1], [1, 1],
            ], colors: [
                Theme.ink, Theme.violet.opacity(0.35), Theme.ink,
                Theme.teal.opacity(0.2), Theme.ink, Theme.magenta.opacity(0.26),
                Theme.ink, Theme.violet.opacity(0.28), Theme.ink,
            ])
            .overlay(Theme.ink.opacity(0.35))
        }
        .ignoresSafeArea()
    }
}
