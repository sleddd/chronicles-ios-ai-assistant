import CoreText
import SwiftUI

/// The redesign's tokens: one place for the colours, spacing, corners and type that every
/// atom, molecule and screen draws from. Nothing in the screens sets a raw number or colour.
extension Theme {
    // MARK: colour

    /// The page: black. Nothing sits in a box on it: groups are set apart by space and thin lines.
    static let canvas = Color.black
    static let canvasLower = Color.black
    /// The unlock screen: the faint teal glow on its dark page,
    /// its fields' fill and outline, the cyan of its link and button, and the button's words.
    static let nightTeal = Color(red: 0x03 / 255, green: 0x50 / 255, blue: 0x5E / 255)
    static let fieldNight = Color(red: 0x08 / 255, green: 0x08 / 255, blue: 0x0A / 255)
    static let fieldNightEdge = Color(red: 0x3A / 255, green: 0x3D / 255, blue: 0x44 / 255)
    static var glowCyan: Color { AccentPalette.shared.color }
    static var glowCyanLight: Color { AccentPalette.shared.color.mix(with: .white, by: 0.25) }
    static let glowButtonText = Color(red: 0x01 / 255, green: 0x2E / 255, blue: 0x2E / 255)
    static var linkCyan: Color { AccentPalette.shared.color }
    static let lockBody = Color(red: 0xB8 / 255, green: 0xBE / 255, blue: 0xCC / 255)
    /// The words under Home's greeting: a quiet white, set back from the greeting.
    static let homeDetail = Color.white.opacity(0.55)
    /// The page (ScreenBackground): a plain charcoal-black, with no colour in it.
    static let canvasDeep = Color(red: 0x0C / 255, green: 0x0C / 255, blue: 0x0D / 255)
    /// The fill of a field you type in (and an empty progress bar), a raised one, and the thin
    /// lines between rows and round the controls.
    static let surface = Color.white.opacity(0.08)
    static let surfaceRaised = Color.white.opacity(0.13)
    static let hairline = Color.white.opacity(0.14)
    /// The card that stands out on a panel (what is happening now): teal-tinted, with a teal edge.
    static let highlight = Color(red: 0.059, green: 0.165, blue: 0.176)

    /// Chronicles' teal, from its ring: bright, normal and deep.
    /// A card sitting on a panel, as the stops of Today's Plan, and the lavender that panel is drawn in.
    // Today's Plan, as measured from its design
    static let planCard = Color(red: 0x22 / 255, green: 0x22 / 255, blue: 0x25 / 255)
    /// The person's accent from Chronicles (see AccentPalette).
    static var planAccent: Color { AccentPalette.shared.color }
    static let planText = Color(red: 0xF0 / 255, green: 0xF0 / 255, blue: 0xF4 / 255)
    static let planSecondary = Color(red: 0x9E / 255, green: 0xA3 / 255, blue: 0xAD / 255)
    static let planDivider = Color(red: 0x3A / 255, green: 0x3C / 255, blue: 0x44 / 255)
    static let planButtonOutline = Color(red: 0x8A / 255, green: 0x93 / 255, blue: 0xA3 / 255)
    static let planButtonText = Color(red: 0x15 / 255, green: 0x15 / 255, blue: 0x1C / 255)
    /// A day a habit wasn't kept, in its strip of days.
    static let planEmptyDay = Color(red: 0x3A / 255, green: 0x3A / 255, blue: 0x3E / 255)
    /// The round box beside a priority.
    static let planRing = Color(red: 0xBC / 255, green: 0xBD / 255, blue: 0xC2 / 255)
    static var accentBright: Color { AccentPalette.shared.color.mix(with: .white, by: 0.35) }
    static var accent: Color { AccentPalette.shared.color }
    static var accentDeep: Color { AccentPalette.shared.color.mix(with: .black, by: 0.3) }
    /// The teal as a quiet wash behind an icon or a selected tab.
    static var accentWash: Color { AccentPalette.shared.color.opacity(0.14) }
    /// Where the teal meets the violet on the main buttons and glowing cards.
    static let auroraViolet = Color(red: 0.55, green: 0.42, blue: 0.95)

    // MARK: space and shape

    enum Space {
        static let tiny: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 16
        static let extraLarge: CGFloat = 24
        static let huge: CGFloat = 32
    }

    enum Radius {
        static let card: CGFloat = 24
        static let tile: CGFloat = 18
        static let field: CGFloat = 12
    }

    /// The widest the content gets in a sheet (a new task, a task's details, More): a phone-shaped column, centred.
    static let contentColumn: CGFloat = 640

    /// From this width on (an iPad, a wide window) pages have wider side margins.
    static let wideWidth: CGFloat = 700
    /// The room at the sides of a page: wider on an iPad, as Home has it.
    static func pageMargin(forWidth width: CGFloat) -> CGFloat { width >= wideWidth ? 56 : Space.extraLarge }

    // MARK: type

    /// Work Sans (headings) at any weight. Falls back to the system font if the file isn't loaded.
    static func workSans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Work Sans", size: scaled(size)).weight(weight)
    }

    /// Open Sans at an exact weight on its 300 to 800 scale (400 regular, 600 semibold).
    static func openSans(_ size: CGFloat, weightValue: CGFloat) -> Font {
        variableFont("Open Sans", size, weightValue: weightValue)
    }

    private static func variableFont(_ family: String, _ size: CGFloat, weightValue: CGFloat) -> Font {
        let weightAxis = 0x77676874 // 'wght'
        let attributes: [CFString: Any] = [kCTFontFamilyNameAttribute: family, kCTFontVariationAttribute: [weightAxis: weightValue]]
        return Font(CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), scaled(size), nil))
    }

    /// Open Sans (the text and labels under the headings), as in Chronicles.
    static func openSans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Open Sans", size: scaled(size)).weight(weight)
    }
}

/// The named type styles. Screens ask for a style, never a size.
enum SmithTextStyle {
    /// The greeting at the top of Home.
    case display
    /// The greeting beside the orb on Home.
    case greeting
    case screenTitle
    case heroTitle
    case sectionTitle
    /// The title of a panel on Home and Today.
    case panelTitle
    case rowTitle
    case body
    case detail
    case caption
    case tabLabel
    /// The title of a widget on Home drawn as a timeline (Today's Plan): large and thin.
    case widgetTitle
    /// A timeline stop's headline, its smaller text and its time, then its button and link labels. Only the headline (the highlighted card's title) is Work Sans, Light like the widget title; everything else on the cards is Open Sans. No letter spacing.
    case timelineHeadline
    case timelineText
    case timelineTime
    case timelineNow
    case timelineAction
    case timelineLink
    /// The Home widgets drawn like Today's Plan (Wellness, Focus): the count beside a title, a
    /// line's words and its grey value, a pill's word, a boxed line's title, and a priority.
    /// The greeting at the top of Home.
    case homeGreeting
    /// The date, weather and city under the greeting.
    case homeDetail
    case widgetNote
    /// The same, smaller, for a widget at half a phone's width: its title, a line's words and its value.
    case widgetTitleCompact
    case widgetItemCompact
    case widgetDetailCompact
    case widgetItem
    case widgetDetail
    case widgetPill
    case widgetBoxTitle
    case focusTitle

    var font: Font {
        switch self {
        // Headings: Work Sans, thin and airy
        case .display: Theme.workSans(40, .light)
        case .greeting: Theme.workSans(30, .light)
        case .screenTitle: Theme.workSans(34, .light)
        case .heroTitle: Theme.workSans(24, .light)
        case .sectionTitle: Theme.workSans(22, .light)
        case .panelTitle: Theme.workSans(19, .medium)
        // Everything under them: Open Sans, regular weight
        case .rowTitle: Theme.openSans(16, .regular)
        case .body: Theme.openSans(15, .regular)
        case .detail: Theme.openSans(13, .regular)
        case .caption: Theme.openSans(12, .regular)
        case .tabLabel: Theme.openSans(11, .medium)
        case .widgetTitle: Theme.workSans(22, .light)
        case .timelineHeadline: Theme.workSans(TodaysPlanWidget.Metrics.headlineSize, .light)
        case .timelineText: Theme.openSans(14.5, .regular)
        case .timelineTime: Theme.openSans(12.5, .regular)
        case .timelineNow: Theme.openSans(12.5, weightValue: 625)
        case .timelineAction: Theme.openSans(15, .medium)
        case .timelineLink: Theme.openSans(17, .regular)
        case .homeGreeting: Theme.workSans(34, .light)
        case .homeDetail: Theme.openSans(15, .regular)
        case .widgetNote: Theme.openSans(17, .regular)
        case .widgetTitleCompact: Theme.workSans(19, .light)
        case .widgetItemCompact: Theme.openSans(15, .regular)
        case .widgetDetailCompact: Theme.openSans(13, .regular)
        case .widgetItem: Theme.openSans(18, .regular)
        case .widgetDetail: Theme.openSans(15, .regular)
        case .widgetPill: Theme.openSans(17, .semibold)
        case .widgetBoxTitle: Theme.openSans(16, .regular)
        case .focusTitle: Theme.openSans(17, .regular)
        }
    }

    var color: Color {
        switch self {
        case .display, .greeting, .screenTitle, .heroTitle, .sectionTitle, .panelTitle, .rowTitle, .body: Theme.text
        case .widgetTitle, .timelineHeadline, .timelineText, .widgetItem, .widgetBoxTitle, .focusTitle: Theme.planText
        case .widgetNote, .widgetDetail, .widgetDetailCompact: Theme.planSecondary
        case .widgetTitleCompact, .widgetItemCompact: Theme.planText
        case .homeGreeting: Theme.text
        case .homeDetail: Theme.homeDetail
        case .widgetPill: Theme.planAccent
        case .timelineNow, .timelineLink: Theme.planAccent
        case .timelineAction: Theme.planText
        case .timelineTime: Theme.planSecondary
        case .detail: Theme.dim
        case .caption, .tabLabel: Theme.faint
        }
    }
}

extension View {
    /// A CSS-style line height: `multiple` times the font size per line, the extra shared
    /// above and below each line. `naturalHeight` is what the font sets on its own, as a
    /// multiple of its size (Open Sans 1.36, Work Sans 1.17).
    func lineHeight(_ multiple: CGFloat, fontSize: CGFloat, naturalHeight: CGFloat = 1.36) -> some View {
        let extra = max(0, multiple * fontSize - fontSize * naturalHeight)
        return lineSpacing(extra).padding(.vertical, extra / 2)
    }
}
