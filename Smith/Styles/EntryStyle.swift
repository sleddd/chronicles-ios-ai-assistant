import SwiftUI

/// The entry form's look, taken from Chronicles' dark theme (App.tsx's DARK_CSS_VARS, formKit,
/// EntryForm's card rows): its panel, edges, words and spacing. The accent is the person's own.
enum EntryStyle {
    // Colours
    static let panel = hex(0x181A1E)          // --bg-panel
    static let borderCard = hex(0x2C2E33)     // --border-card: the card's edge and the field boxes
    static let borderSubtle = hex(0x27292D)   // --border-subtle: the line between rows
    static let borderStrong = hex(0x3A3C42)   // --border-strong: a switch that is off
    static let textPrimary = hex(0xE6E9ED)
    static let textSecondary = hex(0xCDD2D9)
    static let textSoft = hex(0xAAB2BC)
    static let textMuted = hex(0x949EAA)
    static let textHint = hex(0x8F99A6)       // placeholders
    static let danger = hex(0xD48181)
    static var accent: Color { AccentPalette.shared.color }

    // Shape and spacing
    static let cardRadius: CGFloat = 14
    static let boxRadius: CGFloat = 10
    static let boxHeight: CGFloat = 48
    /// The card's sides (36px), and the quick entry's 10px more on the left.
    static let cardSide: CGFloat = 36
    static let quickExtraLeft: CGFloat = 10
    /// A row's label column and the most its field takes, side by side from this card width on.
    static let labelColumn: CGFloat = 200
    static let fieldMax: CGFloat = 600
    static let columnGap: CGFloat = 24
    static let rowsSideBySideFrom: CGFloat = 600
    /// The narrow card's sides.
    static let narrowSide: CGFloat = 20

    // Type
    static let body = Theme.openSans(16)
    static let prompt = Theme.workSans(18, .light)

    private static func hex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

extension EnvironmentValues {
    /// The entry card is wide enough for each row's label beside its field (else the label sits above).
    @Entry var entryRowsSideBySide = true
}
