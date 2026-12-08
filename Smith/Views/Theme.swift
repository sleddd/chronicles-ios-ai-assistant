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

/// Whether Smith is on screen: in front on the iPad, or with a window showing on the Mac.
/// The moving background and the orb rest when it isn't, and on the iPad the screen is
/// covered (the app switcher keeps a picture of it).
@MainActor @Observable
final class SceneActivity {
    static let shared = SceneActivity()
    private(set) var isVisible = true

    private init() {
        let center = NotificationCenter.default
        #if os(macOS)
        center.addObserver(forName: NSApplication.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isVisible = NSApp.occlusionState.contains(.visible) }
        }
        #else
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isVisible = false }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isVisible = true }
        }
        #endif
    }
}

private struct PrivacyCover: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content.overlay { if !SceneActivity.shared.isVisible { Theme.ink.ignoresSafeArea() } }
        #else
        content
        #endif
    }
}

extension View {
    /// Covers a sheet while Smith is not in front. Sheets sit above the cover on the main
    /// window, so each one carries its own.
    func privacyCover() -> some View { modifier(PrivacyCover()) }
}

/// Small print: the notes under settings, the labels over parts of a card. Written as
/// ordinary sentences (no capitals, no letter spacing), two points up from the size asked
/// for, which was chosen when these were set in capitals.
struct Caption: View {
    let text: String
    var size: CGFloat = 10
    var color: Color = Theme.dim
    init(_ text: String, size: CGFloat = 10, color: Color = Theme.dim) { self.text = text; self.size = size; self.color = color }
    var body: some View {
        Text(text).font(Theme.rounded(max(size + 2, 12))).foregroundStyle(color)
    }
}

/// Near-black with soft colour glows that drift slowly behind everything.
struct GlowBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Still while Smith is off screen, and when the device asks for less motion
        let resting = reduceMotion || !SceneActivity.shared.isVisible
        TimelineView(.animation(minimumInterval: 1 / 20, paused: resting)) { tl in
            let t = reduceMotion ? 0 : tl.date.timeIntervalSinceReferenceDate
            let a = Float(sin(t / 7) * 0.12), b = Float(cos(t / 9) * 0.12), c = Float(sin(t / 11) * 0.1)
            // Teal on the left, magenta on the right, violet above
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5 + a, 0], [1, 0],
                [0, 0.5 + b], [0.5 + c, 0.45 + a], [1, 0.5 - b],
                [0, 1], [0.5 - c, 1], [1, 1],
            ], colors: [
                Theme.ink, Theme.violet.opacity(0.35), Theme.ink,
                Theme.teal.opacity(0.2), Theme.ink, Theme.magenta.opacity(0.26),
                Theme.ink, Theme.violet.opacity(0.28), Theme.ink,
            ])
            .overlay(Theme.ink.opacity(0.35))
        }
        .ignoresSafeArea()
    }
}

/// Set when a screen is shown as a page in the main window (under the tabs);
/// its close button goes back to Today instead of dismissing a sheet.
private struct PageCloseKey: EnvironmentKey { static let defaultValue: (@MainActor () -> Void)? = nil }
extension EnvironmentValues {
    var pageClose: (@MainActor () -> Void)? {
        get { self[PageCloseKey.self] }
        set { self[PageCloseKey.self] = newValue }
    }
}

/// A titled screen: Today, Goals, Me and Settings. In the main window it's a
/// full-width page under the tabs; presented on its own (an editor) it's a glass sheet.
struct GlassSheet<Content: View>: View {
    let title: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pageClose) private var pageClose
    @ViewBuilder var content: Content

    var body: some View {
        if let pageClose {
            VStack(alignment: .leading, spacing: 22) {
                // No title row at all when the title is empty (the Today page: its tab says
                // what it is, and changing tabs closes it), so the content starts at the top
                if !title.isEmpty {
                    HStack {
                        Text(title).font(Theme.rounded(16, .semibold)).foregroundStyle(Theme.text)
                        Spacer()
                        Button { pageClose() } label: {
                            Image(systemName: "xmark").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.soft)
                                .frame(width: 44, height: 44).overlay(Circle().stroke(.white.opacity(0.13)))
                        }
                        .buttonStyle(.tap).help("Back to Home").accessibilityLabel("Back to Home")
                    }
                }
                ScrollView { VStack(alignment: .leading, spacing: 16) { content }.lineSpacing(Theme.readingSpacing).padding(.bottom, 32).frame(maxWidth: .infinity, alignment: .leading) }
                    .scrollIndicators(.hidden)
            }
            .foregroundStyle(Theme.text)
        } else {
            ZStack {
                GlowBackground()
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Caption(title, size: 12, color: Theme.text)
                        Spacer()
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.dim)
                                .padding(10).background(.ultraThinMaterial, in: Circle())
                        }.buttonStyle(.tap).accessibilityLabel("Close")
                    }
                    .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 12)
                    ScrollView { VStack(alignment: .leading, spacing: 16) { content }.lineSpacing(Theme.readingSpacing).padding(.horizontal, 24).padding(.bottom, 32).frame(maxWidth: .infinity, alignment: .leading) }
                }
            }
            .environment(\.colorScheme, .dark)
            .foregroundStyle(Theme.text)
            #if os(macOS)
            .frame(minWidth: 460, minHeight: 560)
            #endif
            .privacyCover()
            // Locked while a sheet is open: it closes with everything else
            .onChange(of: app.chronicles.isLocked) { _, locked in if locked { dismiss() } }
        }
    }
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(Theme.rounded(15, .semibold)).foregroundStyle(Theme.soft).padding(.top, 34).padding(.bottom, 4) }
}

struct GlassCard<Content: View>: View {
    /// A heading inside the card, with a hairline under it, before what the card holds.
    var title: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let title {
                Text(title).font(Theme.rounded(16, .semibold)).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                Rectangle().fill(.white.opacity(0.1)).frame(height: 1).padding(.bottom, 4)
            }
            content
        }
        .padding(.horizontal, 26).padding(.vertical, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .smithCard(radius: 20)
        // Titled cards follow one another down a page: room between them
        .padding(.top, title == nil ? 0 : 14)
    }
}

/// A reply as it is read on the screen: the voice cues (*laughs*, *dryly*) are for the voice
/// to perform, not words to read, so they are left out of the text.
func emoteText(_ s: String, emote: Color) -> Text {
    // **bold** keeps its words; a voice cue (*laughs*) is left out; emphasis (*keep*) stays, in italics
    var t = s.replacingOccurrences(of: "**", with: "")
    t = Asterisks.map(t, cue: { _ in " " }, emphasis: { "\u{1}\($0)\u{2}" })
    t = t.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
    t = t.replacingOccurrences(of: #" +([.,;:!?…])"#, with: "$1", options: .regularExpression)
    t = t.replacingOccurrences(of: #"(?m)^ +"#, with: "", options: .regularExpression)
    t = t.trimmingCharacters(in: .whitespacesAndNewlines)
    // The emphasized words, marked above, set in italics
    var out = Text("")
    for (i, piece) in t.components(separatedBy: "\u{1}").enumerated() {
        if i == 0 { out = Text(verbatim: piece); continue }
        let parts = piece.components(separatedBy: "\u{2}")
        let emphasis = Text(verbatim: parts[0]).italic()
        let rest = Text(verbatim: parts.dropFirst().joined(separator: "\u{2}"))
        out = Text("\(out)\(emphasis)\(rest)")
    }
    return out
}

extension View {
    /// The glass card used on the home and letters pages: faint fill, hairline edge.
    func smithCard(radius: CGFloat = 24) -> some View {
        self
            .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .background(.ultraThinMaterial.opacity(0.5), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(.white.opacity(0.09)))
    }
}
