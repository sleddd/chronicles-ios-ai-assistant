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
    /// Held still, eyes open and looking ahead (as for the app icon), as with less motion.
    var isStill = false
    /// A look to draw instead of the chosen one (the avatar picker's previews).
    var avatar: OrbAvatar? = nil
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || isStill }

    private let bodyTeal = Theme.teal
    // The glass orb's look, measured from its design and matched to it point by point: a bubble
    // lit from the top left. Angles go round as SwiftUI turns them: 0 at the right, clockwise,
    // so 0.625 is the top left and 0.25 straight down.
    private static func hex(_ value: Int, _ alpha: Double = 1) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255).opacity(alpha)
    }
    /// The body, from its top left to its bottom right: cyan, through blue, to indigo.
    private static let bodyStops: [Gradient.Stop] = [
        .init(color: hex(0x55EEF6), location: 0), .init(color: hex(0x40DDF5), location: 0.21), .init(color: hex(0x40B4F4), location: 0.36),
        .init(color: hex(0x3F90EE), location: 0.5), .init(color: hex(0x3A70F4), location: 0.64), .init(color: hex(0x4456FA), location: 0.79),
        .init(color: hex(0x7054FD), location: 0.93), .init(color: hex(0x7A58FD), location: 1),
    ]
    /// The light round him, by direction: teal where the light strikes (the left, a little above the middle), blue under him.
    private static let haloStops: [Gradient.Stop] = [
        .init(color: hex(0x332DC8), location: 0), .init(color: hex(0x5438D6), location: 0.125), .init(color: hex(0x4A86FA), location: 0.25),
        .init(color: hex(0x1A56A8), location: 0.375), .init(color: hex(0x0A86A6), location: 0.46), .init(color: hex(0x10DCD0), location: 0.56),
        .init(color: hex(0x18A8C8), location: 0.66), .init(color: hex(0x1B9CC6), location: 0.75), .init(color: hex(0x2A50C0), location: 0.875), .init(color: hex(0x332DC8), location: 1),
    ]
    /// How strong that light is in each direction: strongest at the left a little above the middle, nearly none at the right.
    private static let haloStrength: [Gradient.Stop] = [
        .init(color: .black.opacity(0.12), location: 0), .init(color: .black.opacity(0.22), location: 0.125), .init(color: .black.opacity(0.38), location: 0.25),
        .init(color: .black.opacity(0.25), location: 0.375), .init(color: .black.opacity(0.7), location: 0.46), .init(color: .black, location: 0.56),
        .init(color: .black.opacity(0.55), location: 0.66), .init(color: .black.opacity(0.25), location: 0.75), .init(color: .black.opacity(0.15), location: 0.875), .init(color: .black.opacity(0.12), location: 1),
    ]
    /// How that light falls off from his rim outward (the rim is at 0.58 of the way): quickly, so it stays close to him.
    private static let haloFalloff: [Gradient.Stop] = [
        .init(color: .black, location: 0), .init(color: .black, location: 0.58), .init(color: .black.opacity(0.42), location: 0.65),
        .init(color: .black.opacity(0.1), location: 0.75), .init(color: .clear, location: 0.9),
    ]
    /// The thin bright line on his rim: near white at the top left, lavender below, violet at the right.
    private static let rimStops: [Gradient.Stop] = [
        .init(color: hex(0x8C72FD), location: 0), .init(color: hex(0xD9BCFF), location: 0.125), .init(color: hex(0xC4D2FF), location: 0.25),
        .init(color: hex(0x4FA0F2, 0.75), location: 0.375), .init(color: hex(0x62D8F4, 0.85), location: 0.48), .init(color: hex(0xF2FFFF), location: 0.625),
        .init(color: hex(0x83FAFE), location: 0.75), .init(color: hex(0x7F9CFE), location: 0.875), .init(color: hex(0x8C72FD), location: 1),
    ]
    /// The light caught just inside his edge: near white at the top left…
    private static let lightInsideStops: [Gradient.Stop] = [
        .init(color: hex(0xE2FEFF, 0), location: 0.515), .init(color: hex(0xE2FEFF, 0.6), location: 0.56),
        .init(color: hex(0xE2FEFF, 0.6), location: 0.59), .init(color: hex(0xE2FEFF, 0), location: 0.635),
    ]
    /// …and lavender along the bottom, violet at the bottom right.
    private static let bounceInsideStops: [Gradient.Stop] = [
        .init(color: hex(0xB68CFF, 0), location: 0.02), .init(color: hex(0xB68CFF, 0.9), location: 0.125),
        .init(color: hex(0x9FB2FF, 0.6), location: 0.25), .init(color: hex(0x9FB2FF, 0), location: 0.36),
    ]
    /// The line of light under him, from left to right.
    private static let underlightColors = [hex(0x2764CA, 0), hex(0x3D83F6), hex(0x5B9CFF), hex(0x5763FB), hex(0x4D37CF), hex(0x4331AE, 0)]
    /// His cheeks: pink on the left, warmer on the right, where the violet light is.
    private static let cheekColors = [hex(0xF7A8DC, 0.75), hex(0xE873F0, 0.8)]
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
        // The look: the one passed in, else the one chosen in Settings
        let look = avatar ?? OrbAvatar.with(id: app.store.settings.orbAvatarID)
        let feature = look.featureColor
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
            // (Arc eyes hold their blink longer: a flat line is easy to miss)
            let blinkLength = look.face == .contentArcs ? 0.3 : 0.13
            let blinking = cycle < blinkLength || (cycle > blinkLength + 0.19 && cycle < blinkLength + 0.3 && Int(time / 4.6) % 3 == 0)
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
                // The light round him: coloured by direction, strongest where the light strikes at the
                // top left, falling off from his rim outward
                if look == .standard {
                    // The light round him: coloured by direction, strongest where the light strikes at the
                    // top left, falling off from his rim outward
                    Circle()
                        .fill(AngularGradient(stops: Self.haloStops, center: .center))
                        .mask(AngularGradient(stops: Self.haloStrength, center: .center))
                        .mask(RadialGradient(stops: Self.haloFalloff, center: .center, startRadius: 0, endRadius: size * 0.86))
                        .frame(width: size * 1.72, height: size * 1.72)
                        .blur(radius: size * 0.02)
                        .opacity(min(1, (active ? 1 : 0.94) + glowPulse * 0.5))
                        .frame(width: size * 1.9, height: size * 1.9)
                    // The line of light under him
                    Ellipse()
                        .fill(LinearGradient(colors: Self.underlightColors, startPoint: .leading, endPoint: .trailing))
                        .frame(width: size * 1.05, height: size * 0.09)
                        .offset(y: size * 0.525)
                        .blur(radius: size * 0.034)
                        .opacity(0.6)
                } else {
                    // The body's light reflected on the floor: its own colors, just under it (the glow
                    // round the body is part of its picture)
                    Ellipse()
                        .fill(LinearGradient(colors: [look.floorColors[0].opacity(0)] + look.floorColors + [look.floorColors[1].opacity(0)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: size * 0.9 * look.frameScale.width, height: size * 0.07)
                        .offset(y: size * (0.5 * look.frameScale.height + 0.02))
                        .blur(radius: size * 0.028)
                        .opacity(0.8)
                }

                if mode == .listening {
                    // Rings that move with their voice
                    ForEach(0..<2) { ringIndex in
                        let pulse = 1 + loud * 0.07 * CGFloat(2 - ringIndex)
                        Circle().stroke(bodyTeal.opacity(0.3 - Double(ringIndex) * 0.1), lineWidth: 1.2)
                            .frame(width: size * (1.3 + CGFloat(ringIndex) * 0.3) * pulse, height: size * (1.3 + CGFloat(ringIndex) * 0.3) * pulse)
                    }
                }

                ZStack {
                    if look == .standard {
                        // The body: a glass bubble lit from the top left
                        Circle()
                            .fill(LinearGradient(stops: Self.bodyStops, startPoint: UnitPoint(x: 0.15, y: 0.15), endPoint: UnitPoint(x: 0.85, y: 0.85)))
                            // A soft lighter haze in the upper middle
                            .overlay(Circle().fill(RadialGradient(colors: [Self.hex(0xE0F6FF, 0.5), Self.hex(0xE0F6FF, 0)],
                                                                  center: UnitPoint(x: 0.41, y: 0.37), startRadius: 0, endRadius: size * 0.36)))
                            // Light caught inside the top-left edge
                            .overlay(Circle().strokeBorder(AngularGradient(stops: Self.lightInsideStops, center: .center), lineWidth: size * 0.08)
                                .blur(radius: size * 0.03))
                            // Light bounced up inside the bottom and bottom-right edge
                            .overlay(Circle().strokeBorder(AngularGradient(stops: Self.bounceInsideStops, center: .center), lineWidth: size * 0.06)
                                .blur(radius: size * 0.024))
                            // A streak of reflection just inside the top left
                            .overlay(Circle().trim(from: 0.552, to: 0.598).stroke(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: size * 0.011, lineCap: .round))
                                .padding(size * 0.06).blur(radius: size * 0.006))
                            // The bright rim
                            .overlay(Circle().strokeBorder(AngularGradient(stops: Self.rimStops, center: .center), lineWidth: max(1, size * 0.01)))
                            .clipShape(Circle())
                            .frame(width: size, height: size)
                    } else {
                        // The body: the avatar's own picture
                        OrbArtBody(avatar: look, size: size)
                            // Thinking: its light brightens and fades slowly
                            .brightness(glowPulse * 0.6)
                    }

                    // The face, turned with the head: it moves toward the side he looks to, a little
                    // foreshortened, and down or up with a nod
                    ZStack {

                    // Cheeks
                    HStack(spacing: size * 0.4) {
                        ForEach(0..<2) { cheekIndex in
                            Ellipse().fill(Self.cheekColors[cheekIndex]).frame(width: size * 0.15, height: size * 0.08).blur(radius: size * 0.022)
                        }
                    }
                    .opacity(look.face.hasCheeks ? 1 + face.cheekGlow + (eyeSmile ? 0.5 : 0) : 0)
                    .offset(x: glance.width * 0.5, y: size * 0.1 + glance.height * 0.5)

                    // Eyes, drawn in the avatar's own way (the laughing arcs, winks and blinks are shared)
                    OrbEyes(style: look.face, color: feature, size: size, eyeWidth: eyeWidth, eyeHeight: eyeHeight,
                            laughing: (face.kind == .laugh && face.amount > 0.4) || eyeSmile,
                            winkingRight: face.kind == .wink && face.amount > 0.3,
                            closed: blinking || face.blinkNow,
                            wideOpen: face.kind == .surprised || face.kind == .afraid)
                        .offset(x: glance.width + tremble, y: -size * 0.06 + glance.height + face.eyeDrop * size)

                    // Brows the avatar always has (arched, or one raised), unless a face brings its own
                    if face.browSlant == nil, look.face == .bigEyesWithBrows || look.face == .halfLidded {
                        OrbStandingBrows(style: look.face, color: feature, size: size, eyeWidth: eyeWidth)
                            .offset(x: glance.width + tremble, y: -size * 0.06 - eyeHeight * 0.5 - size * 0.08 + glance.height)
                    }

                    // Brows: only for a frown, surprise or fear
                    if let slant = face.browSlant {
                        HStack(spacing: size * 0.18) {
                            ForEach(0..<2) { browIndex in
                                Capsule().fill(feature.opacity(0.85))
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
                                FaceArc(curve: curve).stroke(feature.opacity(0.9), style: StrokeStyle(lineWidth: max(1, size * 0.032), lineCap: .round))
                                    .frame(width: size * 0.2, height: size * 0.07)
                            case .open:
                                FaceArc(curve: 1, closed: true).fill(feature.opacity(0.9))
                                    .frame(width: size * 0.2, height: size * 0.11)
                            case .round:
                                Ellipse().fill(feature.opacity(0.9)).frame(width: size * 0.09, height: size * 0.11)
                            case .small:
                                Ellipse().fill(feature.opacity(0.9)).frame(width: size * 0.1, height: size * 0.045)
                            }
                        }
                        .opacity(face.amount)
                        .offset(x: glance.width * 0.6 + tremble, y: size * 0.15)
                    }
                    if mode == .speaking {
                        let mouthShape = OrbMouth.shape(time: time, now: timeline.date, loud: loud, word: app.voice.word)
                        Capsule().fill(feature.opacity(0.9))
                            .frame(width: size * mouthShape.width, height: max(size * 0.022, size * mouthShape.height))
                            .offset(y: size * 0.14)
                    }
                    }
                    .rotation3DEffect(.degrees(head.yaw * 0.9), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                    .rotation3DEffect(.degrees(head.pitch * 0.9), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
                    .offset(x: CGFloat(head.yaw / 20) * size * 0.11 + look.faceOffset.width * size,
                            y: CGFloat(head.pitch / 10) * size * 0.045 + look.faceOffset.height * size)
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
