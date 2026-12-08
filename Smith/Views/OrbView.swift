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
            // How far into the face he's making (0: none), and which
            let giggle = OrbGiggle(since: tl.date.timeIntervalSince(giggleAt), reduceMotion: reduceMotion)
            // A giggle laughs over whatever face he was making
            let face = giggle.active
                ? OrbFace(expression: .laugh, since: tl.date.timeIntervalSince(giggleAt), reduceMotion: reduceMotion, length: OrbGiggle.duration)
                : OrbFace(expression: expression, since: tl.date.timeIntervalSince(expressionAt), reduceMotion: reduceMotion)

            // Bounce. Waiting: a small hop every ten seconds or so, squashing as it lands.
            // A face: a springy pop as it begins. Speaking: a bounce with the voice.
            let hopCycle = t.truncatingRemainder(dividingBy: 10.5)
            let hop: CGFloat = mode == .idle && hopCycle < 0.55 ? CGFloat(sin(hopCycle / 0.55 * .pi)) : 0
            let landing: CGFloat = mode == .idle && hopCycle >= 0.55 && hopCycle < 0.8 ? CGFloat(sin((hopCycle - 0.55) / 0.25 * .pi)) : 0
            let since = tl.date.timeIntervalSince(expressionAt)
            let pop: CGFloat = expression != nil && since >= 0 && since < 0.6 && !reduceMotion
                ? CGFloat(sin(since / 0.6 * .pi * 2.5) * exp(-since * 5)) : 0
            let lift = hop * max(size * 0.09, 3) + (mode == .speaking ? loud * max(size * 0.05, 2) : 0)
                + (mode == .thinking ? CGFloat(sin(t * 3.0)) * max(size * 0.015, 0.8) : 0)
                + giggle.hop * max(size * 0.05, 2)

            // Breathing: a slow squash and stretch, and a gentle float
            let breath = sin(t * 1.5)
            let stretchX = 1 + 0.018 * breath + (mode == .speaking ? loud * 0.04 : 0) + landing * 0.08 - hop * 0.03 + pop * 0.08 + giggle.squish * 0.06
            let stretchY = 1 - 0.018 * breath + (mode == .listening ? 0.03 : 0) + (mode == .speaking ? loud * 0.03 : 0)
                - landing * 0.08 + hop * 0.04 + pop * 0.08 - giggle.squish * 0.05
            // (At least a point and a half, so it still shows on a small orb beside a bubble)
            let float: CGFloat = mode == .idle ? CGFloat(sin(t * 0.9)) * max(size * 0.025, 1.5)
                // Listening: a gentle bob, and a small nod with their voice
                : mode == .listening ? CGFloat(sin(t * 1.1)) * max(size * 0.012, 0.8) + loud * max(size * 0.03, 1.5) : 0

            // A blink every few seconds (two close together now and then)
            let cycle = t.truncatingRemainder(dividingBy: 4.6)
            let blinking = cycle < 0.13 || (cycle > 0.32 && cycle < 0.43 && Int(t / 4.6) % 3 == 0)
            let lid: CGFloat = blinking || face.blinkNow ? 0.12 : 1
            // Now and then while he waits: a smile in his eyes, squeezed into happy arcs for a moment
            let smileCycle = t.truncatingRemainder(dividingBy: 19)
            let eyeSmile = mode == .idle && face.kind == nil && !reduceMotion && smileCycle > 14.6 && smileCycle < 15.8

            // Where it is looking
            let glance: CGSize = {
                switch mode {
                case .idle:
                    // Waiting: the eyes wander slowly about (two rhythms, so it never repeats
                    // exactly), with a quicker look to one side every so often
                    let wander = 0.6 * sin(t * 0.55) + 0.4 * sin(t * 0.23 + 1.3)
                    let g = t.truncatingRemainder(dividingBy: 11)
                    let dart: Double = g > 7.0 && g < 7.9 ? 1 : g > 8.1 && g < 8.8 ? -1 : 0
                    let x = CGFloat(dart != 0 ? dart : wander) * size * 0.07
                    let y = CGFloat(0.5 * sin(t * 0.37 + 0.6)) * size * 0.035
                    return CGSize(width: x, height: y)
                case .listening:
                    // Attentive: eyes on them, drifting only a little, lifting slightly as they speak up
                    let drift = 0.6 * sin(t * 0.5) + 0.4 * sin(t * 0.21 + 2.0)
                    return CGSize(width: CGFloat(drift) * size * 0.03, height: -size * 0.01 - loud * size * 0.015)
                case .thinking:
                    // Scanning: looking up and sweeping side to side, pausing a little at each end
                    let sweep = sin(t * 1.4)
                    let eased = sweep * (1.2 - 0.2 * sweep * sweep)
                    return CGSize(width: CGFloat(eased) * size * 0.08, height: -size * 0.06 + size * 0.015 * CGFloat(sin(t * 2.8)))
                case .speaking: return .zero
                }
            }()
            // Where the head points: turned left or right (yaw) and nodding or looking up (pitch), in degrees
            let scan: CGFloat = mode == .thinking ? glance.width / (size * 0.08) : 0
            let head = OrbHead.pose(mode: mode, t: t, loud: loud, scan: scan, gesture: reduceMotion ? nil : expression,
                                    gestureSince: tl.date.timeIntervalSince(expressionAt))

            // The head turns a little with the eyes
            let tilt: Double = mode == .idle || mode == .thinking ? Double(glance.width / size) * 40
                // Listening: a slow, curious tilt of the head, one way then the other
                : mode == .listening ? 5 * sin(t * 0.4) : 0
            let wiggleTilt = Double(giggle.wiggle) * 10
            // Thinking: the glow brightens and fades slowly
            let glowPulse = mode == .thinking ? 0.12 * (1 + sin(t * 2.0)) : 0
            let eyeScale: CGFloat = (mode == .listening ? 1.22 : 1) * face.eyeScale
            let eyeW = size * 0.085 * eyeScale
            let eyeH = size * 0.15 * eyeScale * lid * face.eyeOpen
            // Afraid: a small tremble
            let tremble = face.kind == .afraid && !reduceMotion ? CGFloat(sin(t * 38)) * size * 0.006 * face.amount : 0

            ZStack {
                // Glow behind
                Circle()
                    .fill(RadialGradient(colors: [body2.opacity((active ? 0.5 : 0.32) + glowPulse), .clear],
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
                        ForEach(0..<2) { i in
                            let winking = face.kind == .wink && i == 1 && face.amount > 0.3
                            let h = winking ? size * 0.02 : max(size * 0.02, eyeH)
                            if (face.kind == .laugh && face.amount > 0.4) || eyeSmile {
                                // Laughing: eyes squeezed into happy arcs
                                FaceArc(curve: -1).stroke(Theme.ink.opacity(0.88), style: StrokeStyle(lineWidth: max(1, size * 0.03), lineCap: .round))
                                    .frame(width: eyeW * 1.5, height: size * 0.06)
                            } else {
                                Capsule().fill(Theme.ink.opacity(0.88))
                                    .frame(width: eyeW, height: h)
                                    .overlay(alignment: .top) {
                                        if !blinking && !face.blinkNow && !winking {
                                            Circle().fill(.white.opacity(0.85)).frame(width: eyeW * 0.36, height: eyeW * 0.36)
                                                .offset(x: eyeW * 0.14, y: eyeH * 0.14)
                                        }
                                    }
                            }
                        }
                    }
                    .offset(x: glance.width + tremble, y: -size * 0.06 + glance.height + face.eyeDrop * size)

                    // Brows: only for a frown, surprise or fear
                    if let slant = face.browSlant {
                        HStack(spacing: size * 0.18) {
                            ForEach(0..<2) { i in
                                Capsule().fill(Theme.ink.opacity(0.75))
                                    .frame(width: eyeW * 1.7, height: max(1, size * 0.024))
                                    .rotationEffect(.degrees(i == 0 ? slant : -slant))
                            }
                        }
                        .opacity(face.amount)
                        .offset(x: glance.width + tremble, y: -size * 0.06 - eyeH * 0.5 - size * (0.07 + face.browLift) + glance.height)
                    }

                    // A mouth: while it talks, or for a face
                    if mode != .speaking, let mouth = face.mouth {
                        Group {
                            switch mouth {
                            case .curve(let c):
                                FaceArc(curve: c).stroke(Theme.ink.opacity(0.8), style: StrokeStyle(lineWidth: max(1, size * 0.032), lineCap: .round))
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
                        let m = OrbMouth.shape(t: t, now: tl.date, loud: loud, word: app.voice.word)
                        Capsule().fill(Theme.ink.opacity(0.8))
                            .frame(width: size * m.width, height: max(size * 0.022, size * m.height))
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
        OrbView(mode: mode, size: size, expression: app.brain.expression?.kind, expressionAt: app.brain.expression?.at ?? .distantPast,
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
            .onChanged { v in
                if let p = rubPoint { rubTravel += hypot(v.location.x - p.x, v.location.y - p.y) }
                rubPoint = v.location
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

/// Where a face is at a moment: it eases in, holds, and eases out.
struct OrbFace {
    static let duration: TimeInterval = 4
    enum Mouth { case curve(CGFloat), open, round, small }

    var kind: OrbExpression?
    /// 0 (no face) to 1 (the full face).
    var amount: CGFloat = 0
    var blinkNow = false

    /// `length`: how long this face lasts, if not the usual `duration`.
    init(expression: OrbExpression?, since t: TimeInterval, reduceMotion: Bool, length: TimeInterval = duration) {
        guard let expression, t >= 0, t < length else { return }
        kind = expression
        let fade: TimeInterval = 0.25
        amount = CGFloat(min(1, t / fade, (length - t) / fade))
        // A blink as a face: two, close together
        if expression == .blink { blinkNow = (t > 0.1 && t < 0.25) || (t > 0.45 && t < 0.6) }
    }

    private func lerp(_ to: CGFloat) -> CGFloat { 1 + (to - 1) * amount }
    var eyeScale: CGFloat {
        switch kind { case .surprised: lerp(1.35); case .afraid: lerp(1.25); default: 1 }
    }
    /// How open the eyes are (a smile squints them).
    var eyeOpen: CGFloat {
        switch kind { case .smile: lerp(0.7); case .wink: lerp(0.8); case .frown: lerp(0.8); default: 1 }
    }
    var eyeDrop: CGFloat {
        switch kind { case .frown: 0.015 * amount; case .smile, .laugh: -0.01 * amount; default: 0 }
    }
    /// Degrees each brow turns (the inner ends down for a frown, up for fear); nil: no brows.
    var browSlant: Double? {
        switch kind { case .frown: 16; case .afraid: -16; case .surprised: 0; default: nil }
    }
    var browLift: CGFloat {
        switch kind { case .surprised: 0.05 * amount; case .afraid: 0.025 * amount; default: 0 }
    }
    var cheekGlow: Double {
        switch kind { case .smile, .laugh, .wink: 0.6 * Double(amount); default: 0 }
    }
    var mouth: Mouth? {
        guard amount > 0 else { return nil }
        switch kind {
        case .smile, .wink: return .curve(1)
        case .laugh: return .open
        case .frown: return .curve(-1)
        case .surprised: return .round
        case .afraid: return .small
        default: return nil
        }
    }
}

/// A giggle at a moment: a quick side-to-side wiggle and little hops of laughter that
/// start at once and settle away. All zero when the device asks for less motion.
struct OrbGiggle {
    static let duration: TimeInterval = 1.5
    private static let shake = 2 * Double.pi * 5.5

    var active = false
    /// -1...1: the lean one way and the other.
    var wiggle: CGFloat = 0
    /// -1...1: the sideways shimmy, a quarter beat behind the lean.
    var shimmy: CGFloat = 0
    /// 0...1: the little hops.
    var hop: CGFloat = 0
    /// 0...1: the squash on each hop.
    var squish: CGFloat = 0

    init(since s: TimeInterval, reduceMotion: Bool) {
        guard s >= 0, s < Self.duration else { return }
        active = true
        guard !reduceMotion else { return }
        // In at once, then settling
        let env = min(1, s / 0.06) * pow(1 - s / Self.duration, 1.4)
        wiggle = CGFloat(sin(s * Self.shake) * env)
        shimmy = CGFloat(sin(s * Self.shake - .pi / 2) * env)
        hop = CGFloat(abs(sin(s * Self.shake / 2)) * env)
        squish = CGFloat(abs(cos(s * Self.shake / 2)) * env * 0.8)
    }
}

/// A curve across its box: `curve` 1 bows down (a smile), -1 bows up (a frown, or a happy eye).
/// `closed`: the curve closed across its top (an open, laughing mouth).
struct FaceArc: Shape {
    var curve: CGFloat
    var closed = false
    func path(in r: CGRect) -> Path {
        var p = Path()
        let top = curve > 0 ? r.minY : r.maxY, bottom = curve > 0 ? r.maxY : r.minY
        p.move(to: CGPoint(x: r.minX, y: top))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: top), control: CGPoint(x: r.midX, y: bottom + (bottom - top)))
        if closed { p.closeSubpath() }
        return p
    }
}

/// Where his head points at a moment: turned left (negative yaw) or right, nodding down
/// (positive pitch) or looking up. Smooth, and different for each mood.
enum OrbHead {
    struct Pose { var yaw: Double; var pitch: Double }

    /// 0 outside the window; rises over the first quarter, holds, falls over the last.
    static func bump(_ t: Double, start: Double, length: Double) -> Double {
        let x = (t - start) / length
        guard x > 0, x < 1 else { return 0 }
        let edge = 0.25
        let v = x < edge ? x / edge : x > 1 - edge ? (1 - x) / edge : 1
        return v * v * (3 - 2 * v)
    }

    /// How long a nod or a shake of the head lasts.
    static let gestureLength: TimeInterval = 1.4

    /// A nod (down and up, three times) or a shake (side to side, three times), strongest at
    /// the start and settling; nothing outside its time.
    static func gesture(_ kind: OrbExpression, since s: TimeInterval) -> Pose {
        guard s >= 0, s < gestureLength else { return Pose(yaw: 0, pitch: 0) }
        let settle = min(1, s / 0.08) * pow(1 - s / gestureLength, 1.2)
        let swing = sin(s / gestureLength * .pi * 6) * settle
        return kind == .shake ? Pose(yaw: 20 * swing, pitch: 0) : Pose(yaw: 0, pitch: 14 * swing)
    }

    /// The pose for the mode, with a nod or a shake of the head on top when one is under way.
    static func pose(mode: OrbView.Mode, t: Double, loud: CGFloat, scan: CGFloat,
                     gesture: OrbExpression?, gestureSince: TimeInterval) -> Pose {
        var p = pose(mode: mode, t: t, loud: loud, scan: scan)
        if let gesture, gesture == .nod || gesture == .shake {
            let g = Self.gesture(gesture, since: gestureSince)
            p.yaw += g.yaw; p.pitch += g.pitch
        }
        return p
    }

    static func pose(mode: OrbView.Mode, t: Double, loud: CGFloat, scan: CGFloat) -> Pose {
        let l = Double(loud)
        switch mode {
        case .idle:
            // A loose routine while he waits: look left, a nod, look right, a quick glance, look up
            let g = t.truncatingRemainder(dividingBy: 16)
            let yaw = -22 * bump(g, start: 1.5, length: 2.4) + 22 * bump(g, start: 7.5, length: 2.4)
                - 12 * bump(g, start: 11.2, length: 1.0) + 4 * sin(t * 0.3)
            let nod = bump(g, start: 4.6, length: 1.4) * sin((g - 4.6) / 1.4 * .pi * 4) * 9
            let up = -10 * bump(g, start: 13, length: 2.2)
            return Pose(yaw: yaw, pitch: nod + up)
        case .speaking:
            // A slow sway as he talks, nodding on the louder words
            return Pose(yaw: 9 * sin(t * 0.7) + 4 * sin(t * 1.9), pitch: l * 10 * sin(t * 7) + 2 * sin(t * 1.3))
        case .listening:
            // Turned toward them, slowly one way and the other, nodding along with their voice
            return Pose(yaw: 8 * sin(t * 0.35), pitch: l * 7 * sin(t * 5) - 3)
        case .thinking:
            // The head follows the scanning eyes, tipped up a little
            return Pose(yaw: Double(scan) * 14, pitch: -6 + 2 * sin(t * 2.8))
        }
    }
}

/// The talking mouth, in step with the voice. Apple's voice: open and closed once for each
/// syllable of the word being said, over the time it takes, then shut until the next word.
/// ElevenLabs: as open as the sound is loud, measured as it plays, so it shuts on the pauses.
/// The shape drifts slowly between wide ("ee") and round ("oo").
enum OrbMouth {
    /// Width and height as fractions of the orb's size.
    static func shape(t: Double, now: Date, loud: CGFloat, word: VoiceIO.SpokenWord?) -> (width: CGFloat, height: CGFloat) {
        let open: Double
        if let word, now.timeIntervalSince(word.at) < word.length + 0.5 {
            let p = now.timeIntervalSince(word.at) / word.length
            open = p >= 0 && p < 1 ? 0.1 + 0.9 * abs(sin(p * .pi * Double(word.syllables))) : 0.04
        } else {
            open = min(1, max(0.04, (Double(loud) - 0.06) * 1.5))
        }
        let roundness = 0.5 + 0.5 * sin(t * 2.6 + 2)
        let height = (0.025 + 0.15 * open) * (1 + 0.2 * roundness)
        let width = 0.15 - 0.05 * roundness + 0.02 * open
        return (CGFloat(width), CGFloat(height))
    }
}
