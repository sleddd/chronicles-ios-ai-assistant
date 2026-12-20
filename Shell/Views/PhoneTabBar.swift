import SwiftUI

/// iPhone's native tab bar. Tapping a tab sends `nav.go`; the highlighted tab
/// follows the route the client reports with `nav.setRoute`.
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
        Tab(title: "Sam", systemImage: "bubble.left.and.bubble.right", route: "/assistant"),
        Tab(title: "More", systemImage: "ellipsis.circle", route: "/menu"),
    ]

    let currentRoute: String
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
                Button {
                    select(tab.route)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.systemImage)
                            .symbolVariant(tab.route == selected ? .fill : .none)
                            .font(.system(size: 20))
                        Text(tab.title).font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                    .foregroundStyle(tab.route == selected ? Color.accentColor : Color.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab.route == selected ? .isSelected : [])
            }
        }
        .padding(.bottom, 2)
        .background(.bar)
    }
}
