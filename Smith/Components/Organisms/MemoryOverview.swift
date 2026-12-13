import SwiftUI
import SmithCore

/// The memory at a glance: a card with the summary's opening words, and what is in it, with
/// how many of each. Shared by Context and the memory tab of the companion's screen.
struct MemoryOverview: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let store = app.store
        let companion = CompanionName.resolved(store.settings.name)
        let sections = MemorySummary.inputs(store.aboutYou)
        let moments = sections[.shared]?.count ?? 0
        NavigationLink(value: Route.fullSummary) { summaryCard }
            .buttonStyle(.tap)
        LinkRow(.fullSummary, icon: "text.alignleft", title: "Full Summary", detail: "Everything \(companion) knows about you, written out to read").surface()
        LinkRow(.aiMemory(.summary), icon: "slider.horizontal.3", title: "Manage Memory", detail: "The memories behind the summary, and memory settings").surface()
        LinkRow(.aiMemory(.summary), icon: "star", title: "Meaningful Moments", detail: "Highlights, wins, and what stood out", accessory: .count(moments)).surface()
        LinkRow(.aiMemory(.history), icon: "bubble.left", title: "Recent Conversations", detail: "Your latest chats with \(companion)", accessory: .count(store.conversations.count)).surface()
    }

    /// The opening of the written summary as one plain paragraph, in a card like the widgets.
    private var summaryCard: some View {
        let store = app.store
        // The opening of the summary: its first part with text (the last written while it is being rewritten)
        let written = store.memorySummary.shown(store.aboutYou, hasMaterial: store.settings.memoryEnabled)
            .compactMap(\.fullText).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let paragraph = written.isEmpty
            ? "Your memory is just beginning. It grows as you talk, and as you tell \(CompanionName.resolved(store.settings.name)) what to keep."
            : written
        return WidgetPanel {
            Text(verbatim: paragraph)
                .font(Theme.openSans(17)).foregroundStyle(Theme.planText).lineSpacing(6)
                .multilineTextAlignment(.leading).lineLimit(8)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
