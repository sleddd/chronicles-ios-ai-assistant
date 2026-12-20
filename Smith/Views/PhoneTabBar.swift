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
    let select: (String) -> Void

    /// The tab whose route the current one is, or is under; none for the rest
    /// (sign-in, or before the client has reported where it is).
    static let assistantRoute = "/assistant"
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
                    VStack(spacing: 4) {
                        if tab.route == Self.assistantRoute {
                            AssistantAvatar(art: assistantArt, look: assistantLook, isSelected: isSelected, ring: accent ?? Color("ChroniclesAccent"))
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
                .buttonStyle(.plain)
                .accessibilityLabel(tab.route == Self.assistantRoute ? assistantName : tab.title)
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

    var body: some View {
        avatar
            .frame(width: 24, height: 24)
            .overlay(Circle().strokeBorder(ring, lineWidth: isSelected ? 1.5 : 0).padding(-2.5))
            .opacity(isSelected ? 1 : 0.85)
    }

    @ViewBuilder private var avatar: some View {
        if let picture = art.flatMap(Self.picture) {
            picture.resizable().scaledToFit()
                .overlay(eyes(color: Self.eyeColor(for: look)).offset(y: look == "familiar_sculpted" ? 1.5 : 0.5))
        } else {
            Circle()
                .fill(LinearGradient(colors: [Color(red: 0x33 / 255, green: 0xc7 / 255, blue: 0xb3 / 255),
                                              Color(red: 0x7d / 255, green: 0x54 / 255, blue: 0xfa / 255)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(eyes(color: Self.ink))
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
    private func eyes(color: Color) -> some View {
        HStack(spacing: 5) {
            Capsule().frame(width: 3, height: 3.8)
            Capsule().frame(width: 3, height: 3.8)
        }
        .foregroundStyle(color)
    }

    private static func picture(at url: URL) -> Image? {
        #if os(iOS)
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        return Image(uiImage: image)
        #else
        guard let image = NSImage(contentsOf: url) else { return nil }
        return Image(nsImage: image)
        #endif
    }
}
