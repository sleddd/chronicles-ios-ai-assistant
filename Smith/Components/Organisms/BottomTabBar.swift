import SwiftUI

/// The bar along the bottom: Home, Journal, + in the middle (a new entry), Health and More
/// (the list of every screen).
struct BottomTabBar: View {
    /// The most room its five buttons take: on a wide screen they stay together in the middle.
    static let buttonsWidth: CGFloat = 460
    let selection: AppTab
    let onSelect: (AppTab) -> Void
    let onAdd: () -> Void
    let onMore: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                item(.home)
                item(.journal)
                addButton
                item(.health)
                moreButton
            }
            .padding(.horizontal, Theme.Space.small)
        }
    }

    private func item(_ tab: AppTab) -> some View {
        Button { onSelect(tab) } label: { label(tab.title, icon: tab.icon, isSelected: selection == tab) }
            .buttonStyle(.plain)
            .accessibilityLabel(tab.title)
            .accessibilityAddTraits(selection == tab ? .isSelected : [])
    }

    /// The + in the middle: a teal disc, raised a little above the rest.
    private var addButton: some View {
        Button(action: onAdd) {
            Image(systemName: "plus").font(.system(size: 19, weight: .regular)).foregroundStyle(Theme.canvas)
                .frame(width: 42, height: 42)
                .background(Theme.accent, in: Circle())
                .shadow(color: Theme.accent.opacity(0.35), radius: 10, y: 3)
                .frame(maxWidth: .infinity).padding(.top, 6).padding(.bottom, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New entry")
    }

    /// More: lit while a screen reached from its list is showing (the companion, settings and the rest).
    private var moreButton: some View {
        let isSelected = selection == .more
        return Button(action: onMore) { label("More", icon: "ellipsis", isSelected: isSelected) }
            .buttonStyle(.plain)
            .accessibilityLabel("More")
            .accessibilityHint("Opens the list of every screen")
    }

    private func label(_ title: String, icon: String, isSelected: Bool) -> some View {
        VStack(spacing: 5) {
            // Health is a spa mark (three petals); the rest are symbols
            if icon == AppTab.health.icon {
                SpaOutlineIcon(color: isSelected ? Theme.accent : Theme.soft, size: 26, lineWidth: 1.4)
            } else {
                Image(systemName: icon).font(.system(size: 22, weight: .light)).frame(height: 26)
            }
            Text(verbatim: title).font(Theme.openSans(11, .medium))
        }
        .foregroundStyle(isSelected ? Theme.accent : Theme.soft)
        .frame(maxWidth: .infinity).padding(.top, 10).padding(.bottom, 6)
        .contentShape(Rectangle())
    }
}
