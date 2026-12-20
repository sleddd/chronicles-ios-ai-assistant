import SwiftUI

/// iPhone's native tab bar, under the web view (never over it). Tapping a tab sends `nav.go`;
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
    let select: (String) -> Void

    /// The tab whose route the current one is, or is under; none for the rest
    /// (sign-in, or before the client has reported where it is).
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
                        Image(systemName: tab.systemImage)
                            .symbolVariant(isSelected ? .fill : .none)
                            .font(.system(size: 21, weight: isSelected ? .semibold : .regular))
                            .frame(height: 26)
                        Text(tab.title)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 9)
                    .padding(.bottom, 3)
                    .foregroundStyle(isSelected ? (accent ?? Color("ChroniclesAccent")) : Color("TabInactive"))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .background(Color("TabBackground"))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color("TabHairline"))
                .frame(height: 0.5)
        }
        .sensoryFeedback(.selection, trigger: selected)
    }
}
