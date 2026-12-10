import SwiftUI
import SmithCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Dark, glowing and calm: near-black with slow violet / indigo glows.
enum Theme {
    static let ink = Color(red: 0.03, green: 0.03, blue: 0.06)
    static let text = Color.white.opacity(0.92)
    static let dim = Color.white.opacity(0.55)
    /// Chat text: softened white, easier on the eyes than full white.
    static let soft = Color.white.opacity(0.78)
    /// The quietest text and icons: still readable (at least 4.5:1 on the background, glows included).
    static let faint = Color.white.opacity(0.5)
    static let violet = Color(red: 0.49, green: 0.33, blue: 0.98)
    static let magenta = Color(red: 0.86, green: 0.30, blue: 0.85)
    static let blue = Color(red: 0.26, green: 0.45, blue: 1.0)
    static let teal = Color(red: 0.20, green: 0.78, blue: 0.70)
    static let rose = Color(red: 0.95, green: 0.55, blue: 0.62)
    static let amber = Color(red: 0.98, green: 0.72, blue: 0.38)

    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .light) -> Font {
        .system(size: scaled(size), weight: weight, design: .rounded)
    }
    /// Letters and what they wrote.
    static func serif(_ size: CGFloat) -> Font { .system(size: scaled(size), design: .serif) }
    /// Prompts and logs shown as sent.
    static func mono(_ size: CGFloat) -> Font { .system(size: scaled(size), design: .monospaced) }

    /// Room between the lines of any text that wraps, on the pages of settings and rules.
    static let readingSpacing: CGFloat = 6

    /// The smallest size any label is shown at.
    static let smallestText: CGFloat = 10
    /// How far the device's text size setting may enlarge the type before rows stop fitting.
    static let largestTextScale: CGFloat = 1.5

    /// A point size following the device's text size setting (iPad). The Mac has no such setting.
    static func scaled(_ size: CGFloat) -> CGFloat {
        #if os(iOS)
        min(UIFontMetrics.default.scaledValue(for: size), size * largestTextScale)
        #else
        size
        #endif
    }
}
