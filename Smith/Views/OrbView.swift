import SwiftUI

/// The talk button, as a little character: a soft round dot with two eyes.
/// - Idle: it floats and breathes, blinks, and glances about now and then.
/// - Listening: it perks up, eyes wide, with soft rings that move with your voice.
/// - Thinking: it looks up and away while its eyes wander.
/// - Speaking: a small mouth moves with the sound.
struct OrbView: View {
    enum Mode { case idle, listening, thinking, speaking }
    var mode: Mode
    var size: CGFloat = 112
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let body1 = Theme.teal
    private let body2 = Theme.violet
    /// Idle and thinking are slow movements: half the display's rate is plenty.
    private static let calmInterval = 1.0 / 30
    /// The moment shown when the device asks for less motion: eyes open, looking ahead.
    private static let stillMoment: TimeInterval = 1

    var body: some View {
        let active = mode == .listening || mode == .speaking
        // The sound level is read here, not by the screen around the orb, so only the orb
        // is redrawn as the microphone hears something
        let loud = active ? CGFloat(min(max(app.voice.level, 0), 1)) : 0
        // Still while Smith is off screen, and when the device asks for less motion
        let resting = reduceMotion || !SceneActivity.shared.isVisible
        TimelineView(.animation(minimumInterval: active ? nil : Self.calmInterval, paused: resting)) { tl in
            let t = reduceMotion ? Self.stillMoment : tl.date.timeIntervalSinceReferenceDate

            // Breathing: a slow squash and stretch, and a gentle float
            let breath = sin(t * 1.5)
            let stretchX = 1 + 0.018 * breath + (mode == .speaking ? loud * 0.04 : 0)
            let stretchY = 1 - 0.018 * breath + (mode == .listening ? 0.03 : 0) + (mode == .speaking ? loud * 0.03 : 0)
            let float = mode == .idle ? CGFloat(sin(t * 0.9)) * size * 0.025 : 0

            // A blink every few seconds (two close together now and then)
            let cycle = t.truncatingRemainder(dividingBy: 4.6)
            let blinking = cycle < 0.13 || (cycle > 0.32 && cycle < 0.43 && Int(t / 4.6) % 3 == 0)
            let lid: CGFloat = blinking ? 0.12 : 1

            // Where it is looking
            let glance: CGSize = {
                switch mode {
                case .idle:
                    // Mostly straight ahead; a short look to one side every so often
                    let g = t.truncatingRemainder(dividingBy: 9)
                    let x: CGFloat = g > 6.2 && g < 7.4 ? 1 : g > 7.6 && g < 8.4 ? -1 : 0
                    return CGSize(width: x * size * 0.045, height: 0)
                case .listening: return CGSize(width: 0, height: -size * 0.01)
                case .thinking: return CGSize(width: size * 0.05 * CGFloat(cos(t * 2.2)) + size * 0.03, height: -size * 0.055 + size * 0.02 * CGFloat(sin(t * 2.2)))
                case .speaking: return .zero
                }
            }()
            let eyeScale: CGFloat = mode == .listening ? 1.22 : 1
            let eyeW = size * 0.085 * eyeScale
            let eyeH = size * 0.15 * eyeScale * lid

            ZStack {
                // Glow behind
                Circle()
                    .fill(RadialGradient(colors: [body2.opacity(active ? 0.5 : 0.32), .clear],
                                         center: .center, startRadius: 4, endRadius: size * 0.95))
                    .frame(width: size * 1.9, height: size * 1.9)
                    .blur(radius: 26)

                if mode == .listening {
                    // Rings that move with their voice
                    ForEach(0..<2) { i in
                        let pulse = 1 + loud * 0.07 * CGFloat(2 - i)
                        Circle().stroke(body1.opacity(0.3 - Double(i) * 0.1), lineWidth: 1.2)
                            .frame(width: size * (1.3 + CGFloat(i) * 0.3) * pulse, height: size * (1.3 + CGFloat(i) * 0.3) * pulse)
                    }
                }

                ZStack {
                    // The body
                    Circle()
                        .fill(LinearGradient(colors: [body1, body2], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(Circle().fill(RadialGradient(colors: [.white.opacity(0.35), .clear],
                                                              center: UnitPoint(x: 0.32, y: 0.26), startRadius: 0, endRadius: size * 0.5)))
                        .frame(width: size, height: size)
                        .shadow(color: body2.opacity(0.55), radius: size * 0.16)

                    // Cheeks
                    HStack(spacing: size * 0.4) {
                        ForEach(0..<2) { _ in
                            Ellipse().fill(Theme.rose.opacity(0.45)).frame(width: size * 0.13, height: size * 0.075).blur(radius: size * 0.02)
                        }
                    }
                    .offset(x: glance.width * 0.5, y: size * 0.1 + glance.height * 0.5)

                    // Eyes, each with a small highlight
                    HStack(spacing: size * 0.2) {
                        ForEach(0..<2) { _ in
                            Capsule().fill(Theme.ink.opacity(0.88))
                                .frame(width: eyeW, height: max(size * 0.02, eyeH))
                                .overlay(alignment: .top) {
                                    if !blinking {
                                        Circle().fill(.white.opacity(0.85)).frame(width: eyeW * 0.36, height: eyeW * 0.36)
                                            .offset(x: eyeW * 0.14, y: eyeH * 0.14)
                                    }
                                }
                        }
                    }
                    .offset(x: glance.width, y: -size * 0.06 + glance.height)

                    // A mouth, only while it talks
                    if mode == .speaking {
                        let wobble = 0.7 + 0.3 * CGFloat(sin(t * 9))
                        Capsule().fill(Theme.ink.opacity(0.8))
                            .frame(width: size * 0.12, height: max(size * 0.03, size * 0.14 * max(loud, 0.25) * wobble))
                            .offset(y: size * 0.14)
                    }
                }
                .scaleEffect(x: stretchX, y: stretchY, anchor: .bottom)
                .offset(y: float)
            }
        }
        .frame(width: size * 1.95, height: size * 1.95)
        .contentShape(Circle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mode == .listening ? "Listening" : mode == .speaking ? "Speaking" : mode == .thinking ? "Thinking" : "Talk")
    }
}

/// The orb as the talk button: a tap starts listening (or sends what was heard). Its
/// look follows what Smith is doing. The middle of the home screen and the typing box share it.
struct TalkOrb: View {
    var size: CGFloat
    @Environment(AppModel.self) private var app

    var body: some View {
        OrbView(mode: mode, size: size)
            .contentShape(Circle())
            .onTapGesture { app.orbTapped() }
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

    private var mode: OrbView.Mode {
        switch app.voice.state {
        case .listening: .listening
        case .speaking: .speaking
        case .idle: app.brain.isThinking ? .thinking : .idle
        }
    }

    private var hint: String {
        if app.voice.state == .listening { return "Listening. A pause sends what you said" }
        if app.draftFromVoice, app.hasDraft, !app.brain.isThinking { return "Sends what is in the box" }
        return "Starts listening"
    }
}
