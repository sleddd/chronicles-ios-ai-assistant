import SwiftUI
import SmithCore

/// The talk button, as a little character: a soft round dot with two eyes.
/// - Idle: it floats and breathes, blinks, and glances about now and then.
/// - Listening: it perks up, eyes wide, with soft rings that move with your voice.
/// - Thinking: it looks up and away while its eyes wander.
/// - Speaking: a mouth that talks: syllables, wide and round shapes, gaps between words, bigger when louder.
struct OrbView: View {
    enum Mode { case idle, listening, thinking, speaking }
    var mode: Mode
    var size: CGFloat = 112
    /// A face he is making, and since when (it eases in, holds, and eases out over `OrbFace.duration`).
    var expression: OrbExpression? = nil
    var expressionAt: Date = .distantPast
    /// When his tummy was last rubbed: he giggles and wiggles for `OrbGiggle.duration`.
    var giggleAt: Date = .distantPast
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let bodyTeal = Theme.teal
    private let bodyViolet = Theme.violet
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
        TimelineView(.animation(minimumInterval: active ? nil : Self.calmInterval, paused: resting)) { timeline in
            let time = reduceMotion ? Self.stillMoment : timeline.date.timeIntervalSinceReferenceDate
            // How far into the face he's making (0: none), and which
            let giggle = OrbGiggle(since: timeline.date.timeIntervalSince(giggleAt), reduceMotion: reduceMotion)
            // A giggle laughs over whatever face he was making
            let face = giggle.active
                ? OrbFace(expression: .laugh, since: timeline.date.timeIntervalSince(giggleAt), reduceMotion: reduceMotion, length: OrbGiggle.duration)
                : OrbFace(expression: expression, since: timeline.date.timeIntervalSince(expressionAt), reduceMotion: reduceMotion)

            // Bounce. Waiting: a small hop every ten seconds or so, squashing as it lands.
            // A face: a springy pop as it begins. Speaking: a bounce with the voice.
            let hopCycle = time.truncatingRemainder(dividingBy: 10.5)
            let hop: CGFloat = mode == .idle && hopCycle < 0.55 ? CGFloat(sin(hopCycle / 0.55 * .pi)) : 0
            let landing: CGFloat = mode == .idle && hopCycle >= 0.55 && hopCycle < 0.8 ? CGFloat(sin((hopCycle - 0.55) / 0.25 * .pi)) : 0
            let expressionAge = timeline.date.timeIntervalSince(expressionAt)
            let pop: CGFloat = expression != nil && expressionAge >= 0 && expressionAge < 0.6 && !reduceMotion
                ? CGFloat(sin(expressionAge / 0.6 * .pi * 2.5) * exp(-expressionAge * 5)) : 0
            let lift = hop * max(size * 0.09, 3) + (mode == .speaking ? loud * max(size * 0.05, 2) : 0)
                + (mode == .thinking ? CGFloat(sin(time * 3.0)) * max(size * 0.015, 0.8) : 0)
                + giggle.hop * max(size * 0.05, 2)

            // Breathing: a slow squash and stretch, and a gentle float
            let breath = sin(time * 1.5)
            let stretchX = 1 + 0.018 * breath + (mode == .speaking ? loud * 0.04 : 0) + landing * 0.08 - hop * 0.03 + pop * 0.08 + giggle.squish * 0.06
            let stretchY = 1 - 0.018 * breath + (mode == .listening ? 0.03 : 0) + (mode == .speaking ? loud * 0.03 : 0)
                - landing * 0.08 + hop * 0.04 + pop * 0.08 - giggle.squish * 0.05
            // (At least a point and a half, so it still shows on a small orb beside a bubble)
            let float: CGFloat = mode == .idle ? CGFloat(sin(time * 0.9)) * max(size * 0.025, 1.5)
                // Listening: a gentle bob, and a small nod with their voice
                : mode == .listening ? CGFloat(sin(time * 1.1)) * max(size * 0.012, 0.8) + loud * max(size * 0.03, 1.5) : 0

            // A blink every few seconds (two close together now and then)
            let cycle = time.truncatingRemainder(dividingBy: 4.6)
            let blinking = cycle < 0.13 || (cycle > 0.32 && cycle < 0.43 && Int(time / 4.6) % 3 == 0)
            let lid: CGFloat = blinking || face.blinkNow ? 0.12 : 1
            // Now and then while he waits: a smile in his eyes, squeezed into happy arcs for a moment
            let smileCycle = time.truncatingRemainder(dividingBy: 19)
            let eyeSmile = mode == .idle && face.kind == nil && !reduceMotion && smileCycle > 14.6 && smileCycle < 15.8

            // Where it is looking
            let glance: CGSize = {
                switch mode {
                case .idle:
                    // Waiting: the eyes wander slowly about (two rhythms, so it never repeats
                    // exactly), with a quicker look to one side every so often
                    let wander = 0.6 * sin(time * 0.55) + 0.4 * sin(time * 0.23 + 1.3)
                    let dartCycle = time.truncatingRemainder(dividingBy: 11)
                    let dart: Double = dartCycle > 7.0 && dartCycle < 7.9 ? 1 : dartCycle > 8.1 && dartCycle < 8.8 ? -1 : 0
                    let x = CGFloat(dart != 0 ? dart : wander) * size * 0.07
                    let y = CGFloat(0.5 * sin(time * 0.37 + 0.6)) * size * 0.035
                    return CGSize(width: x, height: y)
                case .listening:
                    // Attentive: eyes on them, drifting only a little, lifting slightly as they speak up
                    let drift = 0.6 * sin(time * 0.5) + 0.4 * sin(time * 0.21 + 2.0)
                    return CGSize(width: CGFloat(drift) * size * 0.03, height: -size * 0.01 - loud * size * 0.015)
                case .thinking:
                    // Scanning: looking up and sweeping side to side, pausing a little at each end
                    let sweep = sin(time * 1.4)
                    let eased = sweep * (1.2 - 0.2 * sweep * sweep)
                    return CGSize(width: CGFloat(eased) * size * 0.08, height: -size * 0.06 + size * 0.015 * CGFloat(sin(time * 2.8)))
                case .speaking: return .zero
                }
            }()
            // Where the head points: turned left or right (yaw) and nodding or looking up (pitch), in degrees
            let scan: CGFloat = mode == .thinking ? glance.width / (size * 0.08) : 0
            let head = OrbHead.pose(mode: mode, time: time, loud: loud, scan: scan, gesture: reduceMotion ? nil : expression,
                                    gestureSince: timeline.date.timeIntervalSince(expressionAt))

            // The head turns a little with the eyes
            let tilt: Double = mode == .idle || mode == .thinking ? Double(glance.width / size) * 40
                // Listening: a slow, curious tilt of the head, one way then the other
                : mode == .listening ? 5 * sin(time * 0.4) : 0
            let wiggleTilt = Double(giggle.wiggle) * 10
            // Thinking: the glow brightens and fades slowly
            let glowPulse = mode == .thinking ? 0.12 * (1 + sin(time * 2.0)) : 0
            let eyeScale: CGFloat = (mode == .listening ? 1.22 : 1) * face.eyeScale
            let eyeWidth = size * 0.085 * eyeScale
            let eyeHeight = size * 0.15 * eyeScale * lid * face.eyeOpen
            // Afraid: a small tremble
            let tremble = face.kind == .afraid && !reduceMotion ? CGFloat(sin(time * 38)) * size * 0.006 * face.amount : 0

            ZStack {
                // Glow behind
                Circle()
                    .fill(RadialGradient(colors: [bodyViolet.opacity((active ? 0.5 : 0.32) + glowPulse), .clear],
                                         center: .center, startRadius: 4, endRadius: size * 0.95))
                    .frame(width: size * 1.9, height: size * 1.9)
                    .blur(radius: 26)

                if mode == .listening {
                    // Rings that move with their voice
                    ForEach(0..<2) { ringIndex in
                        let pulse = 1 + loud * 0.07 * CGFloat(2 - ringIndex)
                        Circle().stroke(bodyTeal.opacity(0.3 - Double(ringIndex) * 0.1), lineWidth: 1.2)
                            .frame(width: size * (1.3 + CGFloat(ringIndex) * 0.3) * pulse, height: size * (1.3 + CGFloat(ringIndex) * 0.3) * pulse)
                    }
                }

                ZStack {
                    // The body
                    Circle()
                        .fill(LinearGradient(colors: [bodyTeal, bodyViolet], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(Circle().fill(RadialGradient(colors: [.white.opacity(0.35), .clear],
                                                              center: UnitPoint(x: 0.32, y: 0.26), startRadius: 0, endRadius: size * 0.5)))
                        .frame(width: size, height: size)
                        .shadow(color: bodyViolet.opacity(0.55), radius: size * 0.16)

                    // The face, turned with the head: it moves toward the side he looks to, a little
                    // foreshortened, and down or up with a nod
                    ZStack {

                    // Cheeks
                    HStack(spacing: size * 0.4) {
                        ForEach(0..<2) { _ in
                            Ellipse().fill(Theme.rose.opacity(0.45)).frame(width: size * 0.13, height: size * 0.075).blur(radius: size * 0.02)
                        }
                    }
                    .opacity(1 + face.cheekGlow + (eyeSmile ? 0.5 : 0))
                    .offset(x: glance.width * 0.5, y: size * 0.1 + glance.height * 0.5)

                    // Eyes, each with a small highlight
                    HStack(spacing: size * 0.2) {
                        ForEach(0..<2) { eyeIndex in
                            let winking = face.kind == .wink && eyeIndex == 1 && face.amount > 0.3
                            let drawnEyeHeight = winking ? size * 0.02 : max(size * 0.02, eyeHeight)
                            if (face.kind == .laugh && face.amount > 0.4) || eyeSmile {
                                // Laughing: eyes squeezed into happy arcs
                                FaceArc(curve: -1).stroke(Theme.ink.opacity(0.88), style: StrokeStyle(lineWidth: max(1, size * 0.03), lineCap: .round))
                                    .frame(width: eyeWidth * 1.5, height: size * 0.06)
                            } else {
                                Capsule().fill(Theme.ink.opacity(0.88))
                                    .frame(width: eyeWidth, height: drawnEyeHeight)
                                    .overlay(alignment: .top) {
                                        if !blinking && !face.blinkNow && !winking {
                                            Circle().fill(.white.opacity(0.85)).frame(width: eyeWidth * 0.36, height: eyeWidth * 0.36)
                                                .offset(x: eyeWidth * 0.14, y: eyeHeight * 0.14)
                                        }
                                    }
                            }
                        }
                    }
                    .offset(x: glance.width + tremble, y: -size * 0.06 + glance.height + face.eyeDrop * size)

                    // Brows: only for a frown, surprise or fear
                    if let slant = face.browSlant {
                        HStack(spacing: size * 0.18) {
                            ForEach(0..<2) { browIndex in
                                Capsule().fill(Theme.ink.opacity(0.75))
                                    .frame(width: eyeWidth * 1.7, height: max(1, size * 0.024))
                                    .rotationEffect(.degrees(browIndex == 0 ? slant : -slant))
                            }
                        }
                        .opacity(face.amount)
                        .offset(x: glance.width + tremble, y: -size * 0.06 - eyeHeight * 0.5 - size * (0.07 + face.browLift) + glance.height)
                    }

                    // A mouth: while it talks, or for a face
                    if mode != .speaking, let mouth = face.mouth {
                        Group {
                            switch mouth {
                            case .curve(let curve):
                                FaceArc(curve: curve).stroke(Theme.ink.opacity(0.8), style: StrokeStyle(lineWidth: max(1, size * 0.032), lineCap: .round))
                                    .frame(width: size * 0.2, height: size * 0.07)
                            case .open:
                                FaceArc(curve: 1, closed: true).fill(Theme.ink.opacity(0.8))
                                    .frame(width: size * 0.2, height: size * 0.11)
                            case .round:
                                Ellipse().fill(Theme.ink.opacity(0.8)).frame(width: size * 0.09, height: size * 0.11)
                            case .small:
                                Ellipse().fill(Theme.ink.opacity(0.8)).frame(width: size * 0.1, height: size * 0.045)
                            }
                        }
                        .opacity(face.amount)
                        .offset(x: glance.width * 0.6 + tremble, y: size * 0.15)
                    }
                    if mode == .speaking {
                        let mouthShape = OrbMouth.shape(time: time, now: timeline.date, loud: loud, word: app.voice.word)
                        Capsule().fill(Theme.ink.opacity(0.8))
                            .frame(width: size * mouthShape.width, height: max(size * 0.022, size * mouthShape.height))
                            .offset(y: size * 0.14)
                    }
                    }
                    .rotation3DEffect(.degrees(head.yaw * 0.9), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                    .rotation3DEffect(.degrees(head.pitch * 0.9), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
                    .offset(x: CGFloat(head.yaw / 20) * size * 0.11, y: CGFloat(head.pitch / 10) * size * 0.045)
                }
                .rotation3DEffect(.degrees(head.yaw * 0.25), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                .scaleEffect(x: stretchX, y: stretchY, anchor: .bottom)
                .rotationEffect(.degrees(tilt + wiggleTilt), anchor: .bottom)
                .offset(x: giggle.shimmy * max(size * 0.035, 1.5), y: float - lift)
            }
        }
        .frame(width: size * 1.95, height: size * 1.95)
        .contentShape(Circle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mode == .listening ? "Listening" : mode == .speaking ? "Speaking" : mode == .thinking ? "Thinking" : "Talk")
    }
}
