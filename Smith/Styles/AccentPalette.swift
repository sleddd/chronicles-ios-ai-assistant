import SwiftUI

/// The accent the person chose in Chronicles (Settings → Theme → Accent), which Smith draws in
/// everywhere its accent shows: the + in the bar, links, ticks, buttons, widget icons. Chronicles
/// saves the colour's light-theme shade; Smith, being dark, draws each colour's dark-theme shade,
/// as Chronicles does in dark mode. Views redraw when it changes.
@Observable
final class AccentPalette {
    static let shared = AccentPalette()

    /// The saved accent as Chronicles keeps it (a hex colour), or nil before one is known.
    var saved: String?

    /// The colour to draw.
    var color: Color { Self.color(hex: Self.darkShade(for: saved)) }

    /// Chronicles' accents (its ACCENT_IDENTITIES): each colour's light and dark shade.
    static let identities: [(name: String, light: String, dark: String)] = [
        ("Classic teal", "#23706e", "#34a5a2"), ("Terracotta", "#a34f3d", "#db907b"), ("Rosewood", "#a13f59", "#d9849a"),
        ("Mulberry", "#873e68", "#c482ad"), ("Dusty rose", "#a04e70", "#d99ab2"), ("Copper", "#98532f", "#d49a70"),
        ("Amber", "#89621e", "#d7b16c"), ("Olive", "#65702d", "#abb76e"), ("Sage", "#527443", "#98bb87"),
        ("Forest", "#356b50", "#80b69a"), ("Jade", "#28775d", "#6dba9d"), ("Teal", "#347d70", "#65b5a4"),
        ("Lagoon", "#26757e", "#6bbac2"), ("Ocean", "#316b91", "#7cafd0"), ("Steel blue", "#4a687e", "#91adc3"),
        ("Indigo", "#495ba3", "#929fdf"), ("Lavender", "#7058a1", "#b2a0d9"), ("Orchid", "#884b91", "#c393d0"),
        ("Graphite", "#596674", "#a5b0bd"),
    ]

    /// Chronicles' default accent (Classic teal), used until theirs is known.
    static let defaultHex = "#34a5a2"

    /// The shade to draw for a saved accent: one of Chronicles' colours by either of its shades
    /// gives its dark shade; any other hex colour is used as it is; nothing usable, the default.
    static func darkShade(for saved: String?) -> String {
        guard let saved, let hex = validHex(saved) else { return defaultHex }
        return identities.first { $0.light == hex || $0.dark == hex }?.dark ?? hex
    }

    /// A "#rrggbb" (or "#rgb") colour, lowercased and spelled out in full, or nil.
    static func validHex(_ text: String) -> String? {
        let lower = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard lower.hasPrefix("#") else { return nil }
        let digits = lower.dropFirst()
        guard digits.allSatisfy(\.isHexDigit) else { return nil }
        if digits.count == 6 { return lower }
        if digits.count == 3 { return "#" + digits.map { "\($0)\($0)" }.joined() }
        return nil
    }

    static func color(hex: String) -> Color {
        let value = Int(hex.dropFirst(), radix: 16) ?? 0x34A5A2
        return Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}
