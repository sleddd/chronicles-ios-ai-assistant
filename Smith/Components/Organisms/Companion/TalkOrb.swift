import SwiftUI
import SmithCore

/// The orb as the talk button: a tap starts listening (or sends what was heard). Its
/// look follows what Smith is doing. The middle of the home screen and the typing box share it.
struct TalkOrb: View {
    var size: CGFloat
    @Environment(AppModel.self) private var app
    @State private var giggleAt: Date = .distantPast
    /// How far the finger (or pointer) has rubbed since the last giggle, and where it was.
    @State private var rubTravel: CGFloat = 0
    @State private var rubPoint: CGPoint?
    @State private var rubbedAt: Date = .distantPast
    /// This rub has already had him bring up a subject (one per rub, however many giggles).
    @State private var rubSpoke = false

    var body: some View {
        OrbView(mode: mode, size: size, expression: app.brain.expression?.kind, expressionAt: app.brain.expression?.since ?? .distantPast,
                giggleAt: giggleAt)
            .contentShape(Circle())
            // A rub, as on his tummy, makes him giggle and wiggle (no sound). Alongside the
            // tap, not in its place, so a list scrolled from the orb still scrolls
            .simultaneousGesture(rub)
            // A rub that lifts off is not a tap
            .onTapGesture { if Date.now.timeIntervalSince(rubbedAt) > 0.35 { app.orbTapped() } }
            .accessibilityAction(named: "Tickle") { giggle(); app.orbRubbed() }
            // A button to VoiceOver and the keyboard too: Space or Return talks
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Talk to \(app.store.settings.name)")
            .accessibilityHint(hint)
            .accessibilityAction { app.orbTapped() }
            .focusable(interactions: .activate)
            .onKeyPress(keys: [.space, .return], phases: .down) { _ in
                app.orbTapped()
                return .handled
            }
            .help("Talk to \(app.store.settings.name)")
    }

    private var rub: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { drag in
                if let lastPoint = rubPoint { rubTravel += hypot(drag.location.x - lastPoint.x, drag.location.y - lastPoint.y) }
                rubPoint = drag.location
                if rubTravel > 10 { rubbedAt = .now }
                // Rubbing on: another giggle as each one winds down
                if rubTravel > max(size * 0.35, 24), Date.now.timeIntervalSince(giggleAt) > OrbGiggle.duration * 0.7 {
                    giggle()
                    if !rubSpoke { rubSpoke = true; app.orbRubbed() }
                }
            }
            .onEnded { _ in rubPoint = nil; rubTravel = 0; rubSpoke = false }
    }

    private func giggle() {
        giggleAt = .now
        rubTravel = 0
    }

    private var mode: OrbView.Mode {
        switch app.voice.state {
        // Listening once the microphone's sound is arriving; warming up: thinking, so a word
        // isn't said into a microphone that can't hear it yet
        case .listening: app.voice.hearing ? .listening : .thinking
        // Talking only while the voice is actually heard; its audio still on the way: thinking
        case .speaking: app.voice.sounding ? .speaking : .thinking
        case .idle: app.brain.isThinking ? .thinking : .idle
        }
    }

    private var hint: String {
        if app.voice.state == .listening { return "Listening. A pause sends what you said" }
        if app.draftFromVoice, app.hasDraft, !app.brain.isThinking { return "Sends what is in the box" }
        return "Starts listening"
    }
}
