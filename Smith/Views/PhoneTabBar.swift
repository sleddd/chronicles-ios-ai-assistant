import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The native tab bar on iPhone and iPad, under the web view (never over it). Tapping a tab sends `nav.go`;
/// the highlighted tab follows the route the client reports with `nav.setRoute`.
///
/// It looks like Chronicles: the page's light or dark theme (the system's until the page has
/// one), the selected tab in the person's accent as the page draws it (Classic teal,
/// `ChroniclesAccent`, until known), the others in Chronicles' muted text colour
/// (`TabInactive`), on the page colour (`--bg-app`, `TabBackground`) with a hairline in its
/// `--border-subtle` (`TabHairline`), as Chronicles' own phone top bar is. (Solid, not a
/// material: the web view ends above the bar, so there is nothing under it to blur.) The icons are the SF Symbols closest to the Material icons Chronicles' own
/// menu uses for the same places.
struct PhoneTabBar: View {
    struct Tab: Identifiable {
        let title: String
        let systemImage: String
        let route: String
        var id: String { route }
    }

    static let tabs = [
        Tab(title: "Home", systemImage: "house", route: "/dashboard"),
        Tab(title: "Journal", systemImage: "book", route: "/journal"),
        // The plus in its circle: a new entry (an action, not a page)
        Tab(title: "New entry", systemImage: "plus", route: newEntryRoute),
        Tab(title: "Sam", systemImage: "sparkles", route: "/assistant"),
        // Chronicles' page listing every section (never /menu: that is the Kitchen's weekly menu)
        Tab(title: "More", systemImage: "square.grid.2x2", route: "/more"),
    ]

    let currentRoute: String
    /// The page's accent; nil: Chronicles' default.
    var accent: Color?
    /// The assistant's name and avatar, as chosen in Chronicles: the Sam tab shows them.
    var assistantName = "Sam"
    var assistantArt: URL?
    var assistantLook = ""
    /// "idle", "listening" (the microphone is open: the avatar shows its rings) or "thinking"
    var assistantState = "idle"
    /// Listening is switched on (also while a reply is on its way)
    var assistantListeningOn = false
    let select: (String) -> Void

    /// The tab whose route the current one is, or is under; none for the rest
    /// (sign-in, or before the client has reported where it is).
    static let assistantRoute = "/assistant"
    /// The plus's id: not a page (WebShell sends `entry.new` for it).
    static let newEntryRoute = "+new-entry"
    /// The bar's height above the home indicator (ShellViewController lays the web view out above it).
    static let height: CGFloat = 56

    static func selectedRoute(for route: String) -> String? {
        let path = route.split(separator: "?").first.map(String.init) ?? route
        return tabs.first { path == $0.route || path.hasPrefix($0.route + "/") }?.route
    }

    var body: some View {
        let selected = Self.selectedRoute(for: currentRoute)
        HStack(spacing: 0) {
            ForEach(Self.tabs) { tab in
                let isSelected = tab.route == selected
                Button {
                    select(tab.route)
                } label: {
                    if tab.route == Self.newEntryRoute {
                        // No label: the circled plus is the button
                        Image(systemName: "plus")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(Color("TabBackground"))
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(accent ?? Color("ChroniclesAccent")))
                            .frame(maxWidth: .infinity)
                            .padding(.top, 6)
                            .contentShape(Rectangle())
                    } else {
                    VStack(spacing: 4) {
                        if tab.route == Self.assistantRoute {
                            AssistantAvatar(art: assistantArt, look: assistantLook, isSelected: isSelected || assistantListeningOn,
                                            ring: accent ?? Color("ChroniclesAccent"), state: assistantState)
                                .frame(height: 26)
                        } else {
                            Image(systemName: tab.systemImage)
                                .symbolVariant(isSelected ? .fill : .none)
                                .font(.system(size: 21, weight: isSelected ? .semibold : .regular))
                                .frame(height: 26)
                        }
                        Text(tab.route == Self.assistantRoute ? assistantName : tab.title)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 9)
                    .padding(.bottom, 3)
                    .foregroundStyle(isSelected ? (accent ?? Color("ChroniclesAccent")) : Color("TabInactive"))
                    .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.route == Self.assistantRoute
                    ? (assistantState == "listening" ? "\(assistantName), listening. Tap to turn listening off" : "Talk to \(assistantName)")
                    : tab.title)
                .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            }
        }
        // On iPad the tabs stay together in the middle; the bar itself runs the screen's width
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background(Color("TabBackground"))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color("TabHairline"))
                .frame(height: 0.5)
        }
        .sensoryFeedback(.selection, trigger: selected)
    }
}

/// The Sam tab's icon: the avatar chosen in Chronicles (its picture from the bundled client),
/// or, for the standard look, the drawn teal-to-violet orb (Chronicles' ChatOrb colours).
/// A thin ring in the accent marks it when its tab is selected.
private struct AssistantAvatar: View {
    let art: URL?
    /// The look's id ("familiar_sculpted"): its character decides the eyes' colour, as in Chronicles' ChatOrb
    let look: String
    let isSelected: Bool
    let ring: Color
    /// "idle": it floats and blinks. "listening": rings spread out from it. "thinking": it bobs.
    var state = "idle"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let lift = reduceMotion ? 0 : (state == "thinking" ? sin(time * 5) * 1.6 : sin(time * 1.1) * 1.0)
            // A blink every few seconds (never while it listens: its eyes stay open and a little wider)
            let blinking = !reduceMotion && state != "listening" && time.truncatingRemainder(dividingBy: 4.2) < 0.14
            ZStack {
                if state == "listening" { listeningRings(time: time) }
                avatar(blinking: blinking, wideEyed: state == "listening")
                    .offset(y: lift)
            }
            .frame(width: 24, height: 24)
            // Still ring: its page is open, or listening is switched on (between the rings)
            .overlay(Circle().strokeBorder(ring, lineWidth: isSelected && state != "listening" ? 1.5 : 0).padding(-2.5))
            .opacity(isSelected || state != "idle" ? 1 : 0.9)
        }
    }

    /// Two rings that grow out of the avatar and fade, half a beat apart (still, with reduced motion)
    @ViewBuilder private func listeningRings(time: TimeInterval) -> some View {
        if reduceMotion {
            Circle().strokeBorder(ring, lineWidth: 1.5).padding(-4)
        } else {
            ForEach(0..<2, id: \.self) { index in
                let progress = (time / 1.8 + Double(index) * 0.5).truncatingRemainder(dividingBy: 1)
                Circle()
                    .strokeBorder(ring, lineWidth: 1.5)
                    .scaleEffect(0.9 + progress * 1.0)
                    .opacity(0.75 * (1 - progress))
            }
        }
    }

    @ViewBuilder private func avatar(blinking: Bool, wideEyed: Bool) -> some View {
        if let picture = art.flatMap(Self.picture) {
            picture.resizable().scaledToFit()
                .overlay(eyes(color: Self.eyeColor(for: look), blinking: blinking, wideEyed: wideEyed)
                    .offset(y: look == "familiar_sculpted" ? 1.5 : 0.5))
        } else {
            Circle()
                .fill(LinearGradient(colors: [Color(red: 0x33 / 255, green: 0xc7 / 255, blue: 0xb3 / 255),
                                              Color(red: 0x7d / 255, green: 0x54 / 255, blue: 0xfa / 255)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(eyes(color: Self.ink, blinking: blinking, wideEyed: wideEyed))
        }
    }

    /// Chronicles' near-black ink for the eyes (rgba(8, 8, 15, 0.88))
    private static let ink = Color(red: 8 / 255, green: 8 / 255, blue: 15 / 255).opacity(0.88)

    /// The eyes' colour per character (Chronicles' orbAvatars FEATURE)
    private static func eyeColor(for look: String) -> Color {
        switch look.split(separator: "_").first.map(String.init) ?? "" {
        case "analytical": Color(red: 0x7f / 255, green: 0xe8 / 255, blue: 0xff / 255)
        case "wry": Color(red: 0xff / 255, green: 0xf1 / 255, blue: 0xe0 / 255)
        case "imaginative": Color(red: 0xe6 / 255, green: 0xde / 255, blue: 0xff / 255)
        default: ink
        }
    }

    /// Two small eyes, as the face Chronicles draws over every look reads at this size
    private func eyes(color: Color, blinking: Bool, wideEyed: Bool) -> some View {
        let eyeHeight: CGFloat = blinking ? 0.8 : wideEyed ? 4.6 : 3.8
        return HStack(spacing: 5) {
            Capsule().frame(width: 3, height: eyeHeight)
            Capsule().frame(width: 3, height: eyeHeight)
        }
        .foregroundStyle(color)
    }

    /// The pictures already read from the bundle (the avatar redraws many times a second)
    private static var pictures: [URL: Image] = [:]

    private static func picture(at url: URL) -> Image? {
        if let known = pictures[url] { return known }
        #if os(iOS)
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        let picture = Image(uiImage: image)
        #else
        guard let image = NSImage(contentsOf: url) else { return nil }
        let picture = Image(nsImage: image)
        #endif
        pictures[url] = picture
        return picture
    }
}
