import SwiftUI

/// How the companion looks: one of six characters, each as a sphere or a sculpted shape. The body
/// is the owner's artwork (Assets.xcassets/Orbs, cut from the design with its glow and a clear
/// background); the face is drawn live on top, so every avatar blinks, glances, makes faces, talks
/// and listens the same way. Choosing a look never changes behaviour.
struct OrbAvatar: Hashable, Identifiable, Sendable {
    enum Character: String, CaseIterable, Sendable {
        case familiar, expressive, refined, analytical, wry, imaginative

        var title: String { rawValue.capitalized }
    }

    enum Form: String, CaseIterable, Sendable {
        case sphere, sculpted

        var title: String {
            switch self {
            case .sphere: "Round"
            case .sculpted: "Shaped"
            }
        }
    }

    let character: Character
    let form: Form

    var id: String { "\(character.rawValue)_\(form.rawValue)" }

    /// The look anyone has until they choose another.
    static let standard = OrbAvatar(character: .familiar, form: .sphere)

    static let all: [OrbAvatar] = Form.allCases.flatMap { form in
        Character.allCases.map { character in OrbAvatar(character: character, form: form) }
    }

    /// The saved choice, or the standard look for an id that isn't (or is no longer) an avatar.
    static func with(id: String?) -> OrbAvatar {
        all.first { avatar in avatar.id == id } ?? standard
    }

    /// The body's picture in the asset catalog.
    var artName: String { "orb_\(id)" }

    /// The picture's size in the design's pixels (its glow included), as it was cut.
    var artPixels: CGSize {
        switch (character, form) {
        case (.familiar, .sphere): CGSize(width: 231, height: 207)
        case (.expressive, .sphere): CGSize(width: 234, height: 220)
        case (.refined, .sphere): CGSize(width: 213, height: 204)
        case (.analytical, .sphere): CGSize(width: 228, height: 215)
        case (.wry, .sphere): CGSize(width: 232, height: 220)
        case (.imaginative, .sphere): CGSize(width: 233, height: 215)
        case (.familiar, .sculpted): CGSize(width: 224, height: 196)
        case (.expressive, .sculpted): CGSize(width: 204, height: 253)
        case (.refined, .sculpted): CGSize(width: 195, height: 282)
        case (.analytical, .sculpted): CGSize(width: 213, height: 209)
        case (.wry, .sculpted): CGSize(width: 237, height: 210)
        case (.imaginative, .sculpted): CGSize(width: 248, height: 235)
        }
    }

    /// The standard sphere's body is this many of the design's pixels across: an orb of `size`
    /// points shows every avatar at the design's own relative scale.
    static let designPixelsPerOrb: CGFloat = 212
    /// The droplet is tall; a little smaller keeps it the presence of the others.
    private var artScale: CGFloat { character == .refined && form == .sculpted ? 0.86 : 1 }

    /// The body's frame as a share of the orb's size.
    var frameScale: CGSize {
        CGSize(width: artPixels.width / Self.designPixelsPerOrb * artScale,
               height: artPixels.height / Self.designPixelsPerOrb * artScale)
    }

    /// The art as cut is more vivid than the design for some characters: toned to match it.
    var artSaturation: Double { character == .wry ? 0.62 : 1 }
    var artBrightness: Double { character == .wry ? -0.04 : 0 }

    /// Where the face sits, from the body's middle, as a share of the orb's size: the droplet's
    /// face is in its bulb, the gumdrop's a little low.
    var faceOffset: CGSize {
        switch (character, form) {
        case (.refined, .sculpted): CGSize(width: -0.02, height: 0.2)
        case (.familiar, .sculpted): CGSize(width: 0, height: 0.05)
        // Wry's face sits below the middle of the body, as in the design
        case (.wry, .sphere): CGSize(width: 0, height: 0.06)
        case (.wry, .sculpted): CGSize(width: 0.03, height: 0.08)
        default: .zero
        }
    }

    var face: OrbFaceStyle {
        switch character {
        // The round Familiar is the original Sam: its eyes stay exactly as they were
        case .familiar: form == .sphere ? .dotsWithCheeks : .ovalsWithCheeks
        case .expressive: .bigEyesWithBrows
        case .refined: .contentArcs
        case .analytical: .glowingDashes
        case .wry: .halfLidded
        case .imaginative: .contentArcs
        }
    }

    private static func hex(_ value: Int, _ alpha: Double = 1) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255).opacity(alpha)
    }

    /// Eyes, brows and mouth: dark on a light body, light on a dark one.
    var featureColor: Color {
        switch character {
        case .familiar, .expressive, .refined: Theme.ink.opacity(0.88)
        case .analytical: Self.hex(0x7FE8FF)
        case .wry: Self.hex(0xFFF1E0)
        case .imaginative: Self.hex(0xE6DEFF)
        }
    }

    /// The body's light reflected on the floor under it, left to right.
    var floorColors: [Color] {
        switch character {
        case .familiar: [Self.hex(0x3D83F6), Self.hex(0x5763FB)]
        case .expressive: [Self.hex(0x6FA8FF), Self.hex(0xE87FE0)]
        case .refined: form == .sculpted ? [Self.hex(0xFFE2B8, 0.8), Self.hex(0xFFC890, 0.8)] : [Self.hex(0xDCE8FF, 0.7), Self.hex(0xFFE6D2, 0.7)]
        case .analytical: [Self.hex(0x2FA8FF), Self.hex(0x3FD8FF)]
        case .wry: [Self.hex(0x7A50FF), Self.hex(0xC86CFF)]
        case .imaginative: [Self.hex(0x6FA8FF), Self.hex(0xC86CFF)]
        }
    }
}

/// The body: the avatar's picture at the design's scale.
struct OrbArtBody: View {
    let avatar: OrbAvatar
    let size: CGFloat

    var body: some View {
        Image(avatar.artName)
            .resizable()
            .interpolation(.high)
            .frame(width: size * avatar.frameScale.width, height: size * avatar.frameScale.height)
            .saturation(avatar.artSaturation)
            .brightness(avatar.artBrightness)
    }
}

/// The eyes and what goes with them. Every style has pupils (and so blinks).
enum OrbFaceStyle: Sendable {
    /// Small dark eyes with a highlight, and blush (the original orb).
    case dotsWithCheeks
    /// Tall dark ovals with a highlight and a soft blue shine, and blush.
    case ovalsWithCheeks
    /// Large eyes with big highlights, and arched brows.
    case bigEyesWithBrows
    /// Eyes closed in content arcs, which open round for surprise.
    case contentArcs
    /// Two glowing dashes, which grow tall for surprise.
    case glowingDashes
    /// A light eye with the lid low over it and the pupil resting low; one brow raised.
    case halfLidded

    var hasCheeks: Bool { self == .dotsWithCheeks || self == .ovalsWithCheeks }
}

/// The eyes, in the avatar's own way. Laughing squeezes any of them into happy arcs; a wink
/// closes the right one; a blink closes those that have lids.
struct OrbEyes: View {
    /// Wry's lid line: thin, soft and dark; and the shade it casts on the top of the eye.
    static let lidColor = Color(red: 0.42, green: 0.3, blue: 0.36)
    static let lidShade = Color(red: 0.8, green: 0.68, blue: 0.62)
    /// The soft blue light low in a dark eye.
    static let eyeShine = Color(red: 0.35, green: 0.55, blue: 1.0)

    let style: OrbFaceStyle
    let color: Color
    let size: CGFloat
    let eyeWidth: CGFloat
    let eyeHeight: CGFloat
    let laughing: Bool
    let winkingRight: Bool
    let closed: Bool
    /// Surprise or fear: eyes that are lines at rest open up.
    var wideOpen = false

    /// How open the eye is against its resting height (1 at rest, more while listening).
    private var openness: CGFloat { max(0.2, eyeHeight / (size * 0.15)) }

    var body: some View {
        HStack(spacing: style == .bigEyesWithBrows ? size * 0.13 : (style == .halfLidded ? size * 0.16 : size * 0.2)) {
            ForEach(0..<2) { eyeIndex in
                eye(isRight: eyeIndex == 1)
            }
        }
    }

    @ViewBuilder private func eye(isRight: Bool) -> some View {
        let winking = winkingRight && isRight
        if laughing {
            FaceArc(curve: -1).stroke(color, style: StrokeStyle(lineWidth: max(1, size * 0.03), lineCap: .round))
                .frame(width: eyeWidth * 1.5, height: size * 0.06)
        } else {
            switch style {
            case .ovalsWithCheeks:
                // Tall dark ovals: a highlight near the top, a soft blue shine at the bottom
                let ovalHeight = winking ? size * 0.02 : max(size * 0.02, eyeHeight * 1.2)
                Ellipse().fill(color)
                    .frame(width: eyeWidth * 1.35, height: ovalHeight)
                    .overlay(alignment: .bottom) {
                        if !closed && !winking {
                            Ellipse().fill(Self.eyeShine.opacity(0.55))
                                .frame(width: eyeWidth * 0.8, height: ovalHeight * 0.3)
                                .blur(radius: eyeWidth * 0.14)
                                .offset(y: -ovalHeight * 0.06)
                        }
                    }
                    .clipShape(Ellipse())
                    .overlay(alignment: .top) {
                        if !closed && !winking {
                            Circle().fill(.white.opacity(0.92)).frame(width: eyeWidth * 0.4, height: eyeWidth * 0.4)
                                .offset(x: -eyeWidth * 0.08, y: ovalHeight * 0.14)
                        }
                    }
            case .dotsWithCheeks:
                Capsule().fill(color)
                    .frame(width: eyeWidth, height: winking ? size * 0.02 : max(size * 0.02, eyeHeight))
                    .overlay(alignment: .top) {
                        if !closed && !winking {
                            Circle().fill(.white.opacity(0.85)).frame(width: eyeWidth * 0.36, height: eyeWidth * 0.36)
                                .offset(x: eyeWidth * 0.14, y: eyeHeight * 0.14)
                        }
                    }
            case .bigEyesWithBrows:
                // Big round eyes: a blue glow low in the eye, a large highlight top right, a small one bottom left
                let roundWidth = eyeWidth * 2.5
                let roundHeight = winking ? size * 0.02 : max(size * 0.02, eyeHeight * 1.55)
                Ellipse().fill(color)
                    .frame(width: roundWidth, height: roundHeight)
                    .overlay(alignment: .bottom) {
                        if !closed && !winking {
                            Ellipse().fill(Self.eyeShine.opacity(0.7))
                                .frame(width: roundWidth * 0.8, height: roundHeight * 0.36)
                                .blur(radius: roundWidth * 0.1)
                                .offset(y: -roundHeight * 0.04)
                        }
                    }
                    .clipShape(Ellipse())
                    .overlay {
                        if !closed && !winking {
                            Circle().fill(.white.opacity(0.95)).frame(width: roundWidth * 0.36, height: roundWidth * 0.36)
                                .offset(x: roundWidth * 0.16, y: -roundHeight * 0.2)
                            Circle().fill(.white.opacity(0.8)).frame(width: roundWidth * 0.15, height: roundWidth * 0.15)
                                .offset(x: -roundWidth * 0.18, y: roundHeight * 0.2)
                        }
                    }
            case .contentArcs:
                if wideOpen && !closed && !winking {
                    // Surprise or fear: the arcs open into round eyes
                    Ellipse().fill(color)
                        .frame(width: eyeWidth * 1.3, height: max(size * 0.02, eyeHeight))
                        .overlay(alignment: .top) {
                            Circle().fill(.white.opacity(0.85)).frame(width: eyeWidth * 0.4, height: eyeWidth * 0.4)
                                .offset(x: eyeWidth * 0.14, y: eyeHeight * 0.14)
                        }
                } else if closed || winking {
                    // A blink you can see: the arc drops into a long, heavier flat line
                    Capsule().fill(color).frame(width: eyeWidth * 2.3, height: max(1.5, size * 0.034))
                        .offset(y: size * 0.022)
                } else {
                    // At rest a content arc; wider and higher the more open the eye is (listening)
                    FaceArc(curve: -1).stroke(color, style: StrokeStyle(lineWidth: max(1, size * 0.028), lineCap: .round))
                        .frame(width: eyeWidth * 1.8 * min(openness, 1.25), height: size * 0.055 * openness)
                }
            case .glowingDashes:
                Capsule().fill(color)
                    .frame(width: eyeWidth * (wideOpen ? 1.3 : 2.2 * min(openness, 1.25)),
                           height: closed || winking ? max(1, size * 0.012) : (wideOpen ? max(size * 0.03, eyeHeight * 0.9) : size * 0.036))
                    .shadow(color: color, radius: size * 0.035)
            case .halfLidded:
                // Measured from the owner's design: a thin, soft, dark lid line a fifth of the body
                // across and nearly level (a slight tilt down toward the middle). Under it, toward
                // the line's right end on both eyes (a sideways glance), a cream "U": flat on top
                // where it meets the lid, round below, half the lid's length, shaded under the lid.
                let lidLength = size * 0.22
                let creamWidth = size * 0.11
                let creamHeight = size * 0.082 * min(1, openness)
                ZStack(alignment: .top) {
                    if !closed && !winking {
                        UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: creamWidth * 0.5,
                                               bottomTrailingRadius: creamWidth * 0.5, topTrailingRadius: 0, style: .continuous)
                            .fill(LinearGradient(colors: [Self.lidShade, color, color], startPoint: .top, endPoint: .bottom))
                            .frame(width: creamWidth, height: creamHeight)
                            .offset(x: (lidLength - creamWidth) / 2 - size * 0.012)
                    }
                    Capsule().fill(Self.lidColor)
                        .frame(width: lidLength, height: max(1, size * 0.011))
                        .blur(radius: size * 0.003)
                }
                .rotationEffect(.degrees(isRight ? -4 : 4))
                .frame(width: lidLength, height: size * 0.082, alignment: .top)
                // A little lower than the other faces' eyes, away from the brow
                .offset(y: size * 0.025)
            }
        }
    }
}

/// Brows an avatar wears all the time: arched over big eyes, or one raised for a wry look.
struct OrbStandingBrows: View {
    let style: OrbFaceStyle
    let color: Color
    let size: CGFloat
    let eyeWidth: CGFloat

    /// Wry's brow: a warm peach that picks up the rim light.
    static let wryBrowColor = Color(red: 1, green: 0.8, blue: 0.62)

    var body: some View {
        let wry = style == .halfLidded
        HStack(spacing: wry ? size * 0.14 : size * 0.1) {
            ForEach(0..<2) { browIndex in
                let isRight = browIndex == 1
                // Wry: one brow, over the right eye: a long, thin, smooth arc set well above it
                let shows = !wry || isRight
                FaceArc(curve: -1)
                    .stroke(wry ? Self.wryBrowColor : color.opacity(0.8),
                            style: StrokeStyle(lineWidth: max(1, size * (wry ? 0.013 : 0.016)), lineCap: .round))
                    .frame(width: wry ? size * 0.24 : eyeWidth * 2.3, height: size * (wry ? 0.055 : 0.045))
                    .rotationEffect(.degrees(wry ? -5 : (isRight ? 8 : -8)))
                    .offset(x: wry ? size * 0.01 : 0, y: wry ? -size * 0.02 : -size * 0.075)
                    .opacity(shows ? 1 : 0)
            }
        }
    }
}
