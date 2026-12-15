import SwiftUI
import SmithCore

/// More: every screen in the app, and the screens within them, in one list to jump straight to.
/// Grouped as the app is: the day, the companion, planning and settings.
struct MoreMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                HStack {
                    SmithText("Everything", .screenTitle).accessibilityAddTraits(.isHeader)
                    Spacer()
                    IconButton(systemName: "xmark", label: "Close") { dismiss() }
                }
                .padding(.horizontal, Theme.Space.extraLarge).padding(.top, Theme.Space.large)
                ScrollView {
                    MoreMenuList()
                        .padding(.horizontal, Theme.Space.extraLarge).padding(.top, Theme.Space.large).padding(.bottom, Theme.Space.huge)
                        .frame(maxWidth: Theme.contentColumn).frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
            }
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(Theme.text)
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 620)
        #else
        .presentationDetents([.large])
        #endif
    }
}

/// The list inside More: every screen, grouped. Tapping one goes there and closes More.
struct MoreMenuList: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let companion = CompanionName.resolved(app.store.settings.name)
        VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
            section("Your day") {
                row("Home", detail: "Your day at a glance", icon: "house") { app.go(to: .home) }
                row("Journal", detail: "Entries", icon: "book") { app.go(to: .journal) }
                row("Health", detail: "Wellness", icon: "heart") { app.go(to: .health) }
                row("Letters", detail: "Letters from \(app.store.settings.letterName)", icon: "envelope.open") { app.go(to: .home, route: .letters) }
            }
            section("Planning") {
                row("Planning", detail: "Vision · Goals · Milestones · Roadmap · Tasks · Planner", icon: "flag") { app.go(to: .home, route: .planning) }
                row("Finance", detail: "Budget · Reports · Goals · Savings · Debts", icon: "dollarsign.circle") { app.go(to: .home, route: .finance) }
                row("Reminders", detail: "What to bring up, and when", icon: "bell") { app.go(to: .home, route: .reminders) }
            }
            section("Settings") {
                row("Settings", detail: "Everything to set up, in one place", icon: "gearshape") { app.go(to: .more) }
                row(companion, detail: "Looks · Conversation style · Voice · Memory · Letter rules", icon: "sparkles") { app.go(to: .more, route: .settingsSam) }
                row("AI", detail: "Providers · Models · Capabilities", icon: "cpu") { app.go(to: .more, route: .settingsAI) }
                row("App", detail: "Home · Notifications · Weather · Privacy", icon: "slider.horizontal.3") { app.go(to: .more, route: .settingsApp) }
                row("Chronicles", detail: "Your account", icon: "book.closed") { app.go(to: .more, route: .settingsChronicles) }
            }
        }
    }

    /// A group of rows under a small heading, a line between each.
    private func section<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            SmithText(title.uppercased(), .caption, color: Theme.dim)
            RowGroup { rows() }
        }
    }

    private func row(_ title: String, detail: String, icon: String, go: @escaping () -> Void) -> some View {
        ActionRow(icon: icon, title: title, detail: detail) { go() }
    }
}
