import SwiftUI
import SmithCore

/// Where a face is at a moment: it eases in, holds, and eases out.
struct OrbFace {
    static let duration: TimeInterval = 4
    enum Mouth { case curve(CGFloat), open, round, small }

    var kind: OrbExpression?
    /// 0 (no face) to 1 (the full face).
    var amount: CGFloat = 0
    var blinkNow = false

    /// `length`: how long this face lasts, if not the usual `duration`.
    init(expression: OrbExpression?, since elapsed: TimeInterval, reduceMotion: Bool, length: TimeInterval = duration) {
        guard let expression, elapsed >= 0, elapsed < length else { return }
        kind = expression
        let fade: TimeInterval = 0.25
        amount = CGFloat(min(1, elapsed / fade, (length - elapsed) / fade))
        // A blink as a face: two, close together
        if expression == .blink { blinkNow = (elapsed > 0.1 && elapsed < 0.25) || (elapsed > 0.45 && elapsed < 0.6) }
    }

    private func interpolated(toward target: CGFloat) -> CGFloat { 1 + (target - 1) * amount }
    var eyeScale: CGFloat {
        switch kind { case .surprised: interpolated(toward: 1.35); case .afraid: interpolated(toward: 1.25); default: 1 }
    }
    /// How open the eyes are (a smile squints them).
    var eyeOpen: CGFloat {
        switch kind { case .smile: interpolated(toward: 0.7); case .wink: interpolated(toward: 0.8); case .frown: interpolated(toward: 0.8); default: 1 }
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

    init(since elapsed: TimeInterval, reduceMotion: Bool) {
        guard elapsed >= 0, elapsed < Self.duration else { return }
        active = true
        guard !reduceMotion else { return }
        // In at once, then settling
        let envelope = min(1, elapsed / 0.06) * pow(1 - elapsed / Self.duration, 1.4)
        wiggle = CGFloat(sin(elapsed * Self.shake) * envelope)
        shimmy = CGFloat(sin(elapsed * Self.shake - .pi / 2) * envelope)
        hop = CGFloat(abs(sin(elapsed * Self.shake / 2)) * envelope)
        squish = CGFloat(abs(cos(elapsed * Self.shake / 2)) * envelope * 0.8)
    }
}

/// A curve across its box: `curve` 1 bows down (a smile), -1 bows up (a frown, or a happy eye).
/// `closed`: the curve closed across its top (an open, laughing mouth).
struct FaceArc: Shape {
    var curve: CGFloat
    var closed = false
    func path(in rect: CGRect) -> Path {
        var arc = Path()
        let top = curve > 0 ? rect.minY : rect.maxY, bottom = curve > 0 ? rect.maxY : rect.minY
        arc.move(to: CGPoint(x: rect.minX, y: top))
        arc.addQuadCurve(to: CGPoint(x: rect.maxX, y: top), control: CGPoint(x: rect.midX, y: bottom + (bottom - top)))
        if closed { arc.closeSubpath() }
        return arc
    }
}

/// Where his head points at a moment: turned left (negative yaw) or right, nodding down
/// (positive pitch) or looking up. Smooth, and different for each mood.
enum OrbHead {
    struct Pose { var yaw: Double; var pitch: Double }

    /// 0 outside the window; rises over the first quarter, holds, falls over the last.
    static func bump(_ time: Double, start: Double, length: Double) -> Double {
        let progress = (time - start) / length
        guard progress > 0, progress < 1 else { return 0 }
        let edge = 0.25
        let ramp = progress < edge ? progress / edge : progress > 1 - edge ? (1 - progress) / edge : 1
        return ramp * ramp * (3 - 2 * ramp)
    }

    /// How long a nod or a shake of the head lasts.
    static let gestureLength: TimeInterval = 1.4

    /// A nod (down and up, three times) or a shake (side to side, three times), strongest at
    /// the start and settling; nothing outside its time.
    static func gesture(_ kind: OrbExpression, since elapsed: TimeInterval) -> Pose {
        guard elapsed >= 0, elapsed < gestureLength else { return Pose(yaw: 0, pitch: 0) }
        let settle = min(1, elapsed / 0.08) * pow(1 - elapsed / gestureLength, 1.2)
        let swing = sin(elapsed / gestureLength * .pi * 6) * settle
        return kind == .shake ? Pose(yaw: 20 * swing, pitch: 0) : Pose(yaw: 0, pitch: 14 * swing)
    }

    /// The pose for the mode, with a nod or a shake of the head on top when one is under way.
    static func pose(mode: OrbView.Mode, time: Double, loud: CGFloat, scan: CGFloat,
                     gesture: OrbExpression?, gestureSince: TimeInterval) -> Pose {
        var headPose = pose(mode: mode, time: time, loud: loud, scan: scan)
        if let gesture, gesture == .nod || gesture == .shake {
            let gesturePose = Self.gesture(gesture, since: gestureSince)
            headPose.yaw += gesturePose.yaw; headPose.pitch += gesturePose.pitch
        }
        return headPose
    }

    static func pose(mode: OrbView.Mode, time: Double, loud: CGFloat, scan: CGFloat) -> Pose {
        let loudness = Double(loud)
        switch mode {
        case .idle:
            // A loose routine while he waits: look left, a nod, look right, a quick glance, look up
            let cycleTime = time.truncatingRemainder(dividingBy: 16)
            let yaw = -22 * bump(cycleTime, start: 1.5, length: 2.4) + 22 * bump(cycleTime, start: 7.5, length: 2.4)
                - 12 * bump(cycleTime, start: 11.2, length: 1.0) + 4 * sin(time * 0.3)
            let nod = bump(cycleTime, start: 4.6, length: 1.4) * sin((cycleTime - 4.6) / 1.4 * .pi * 4) * 9
            let lookUp = -10 * bump(cycleTime, start: 13, length: 2.2)
            return Pose(yaw: yaw, pitch: nod + lookUp)
        case .speaking:
            // A slow sway as he talks, nodding on the louder words
            return Pose(yaw: 9 * sin(time * 0.7) + 4 * sin(time * 1.9), pitch: loudness * 10 * sin(time * 7) + 2 * sin(time * 1.3))
        case .listening:
            // Turned toward them, slowly one way and the other, nodding along with their voice
            return Pose(yaw: 8 * sin(time * 0.35), pitch: loudness * 7 * sin(time * 5) - 3)
        case .thinking:
            // The head follows the scanning eyes, tipped up a little
            return Pose(yaw: Double(scan) * 14, pitch: -6 + 2 * sin(time * 2.8))
        }
    }
}

/// The talking mouth, in step with the voice. Apple's voice: open and closed once for each
/// syllable of the word being said, over the time it takes, then shut until the next word.
/// ElevenLabs: as open as the sound is loud, measured as it plays, so it shuts on the pauses.
/// The shape drifts slowly between wide ("ee") and round ("oo").
enum OrbMouth {
    /// Width and height as fractions of the orb's size.
    static func shape(time: Double, now: Date, loud: CGFloat, word: VoiceIO.SpokenWord?) -> (width: CGFloat, height: CGFloat) {
        let open: Double
        if let word, now.timeIntervalSince(word.startedAt) < word.length + 0.5 {
            let wordProgress = now.timeIntervalSince(word.startedAt) / word.length
            open = wordProgress >= 0 && wordProgress < 1 ? 0.1 + 0.9 * abs(sin(wordProgress * .pi * Double(word.syllables))) : 0.04
        } else {
            open = min(1, max(0.04, (Double(loud) - 0.06) * 1.5))
        }
        let roundness = 0.5 + 0.5 * sin(time * 2.6 + 2)
        let height = (0.025 + 0.15 * open) * (1 + 0.2 * roundness)
        let width = 0.15 - 0.05 * roundness + 0.02 * open
        return (CGFloat(width), CGFloat(height))
    }
}
