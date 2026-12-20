import SwiftUI

/// A CSS colour from the page, as Chronicles writes its accent: "#rrggbb", "#rgb" or
/// "rgb(r, g, b)". Anything else is not taken.
enum PageColor {
    static func parse(_ text: String) -> Color? {
        guard let (red, green, blue) = components(text) else { return nil }
        return Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }

    /// Red, green and blue from 0 to 1.
    static func components(_ text: String) -> (Double, Double, Double)? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        if trimmed.hasPrefix("#") {
            var digits = String(trimmed.dropFirst())
            if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
            guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
            return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
        }
        if trimmed.hasPrefix("rgb(") || trimmed.hasPrefix("rgba(") {
            let inside = trimmed.drop { $0 != "(" }.dropFirst().prefix { $0 != ")" }
            let parts = inside.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.compactMap(Double.init)
            guard parts.count >= 3, parts[0...2].allSatisfy({ (0...255).contains($0) }) else { return nil }
            return (parts[0] / 255, parts[1] / 255, parts[2] / 255)
        }
        return nil
    }
}
