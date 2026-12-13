import SwiftUI
import SmithCore

/// AI Memory: the written summary, the tags memories carry, and the conversations behind them.
struct AIMemoryScreen: View {
    @Environment(AppModel.self) private var app
    @State private var tab: AIMemoryTab
    @State private var isRefreshing = false
    @State private var confirmClear = false

    init(initialTab: AIMemoryTab) { _tab = State(initialValue: initialTab) }

    var body: some View {
        ScreenTemplate(title: "AI Memory", showsBack: true) {
            TabStrip(tabs: AIMemoryTab.allCases, selection: $tab) { $0.title }
        } content: {
            switch tab {
            case .summary: summary
            case .tags: tags
            case .history: history
            }
        }
        .alert("Clear everything \(CompanionName.resolved(app.store.settings.name)) remembers?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) {
                app.store.aboutYou.clearAll(); app.store.clearConversations(); app.store.memorySummary = MemorySummary.Cache()
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This deletes every memory and conversation summary on this device and, after the next sync, in Chronicles. Letters and reminders stay.") }
        // Brought up to date when the page opens: changed memories at once, new entries after a while (it decides)
        .task { refresh() }
    }

    // MARK: summary

    @ViewBuilder private var summary: some View {
        @Bindable var store = app.store
        let companion = CompanionName.resolved(store.settings.name)
        // (A part about them stands on their entries, conversations and Settings choices too, not only saved memories)
        let shown = store.memorySummary.shown(store.aboutYou, hasMaterial: store.settings.memoryEnabled, chosen: app.brain.chosenInSettings)
        let staleCount = store.memorySummary.stale(store.aboutYou).count
        HeroCard(title: "Your AI Memory", subtitle: "A living summary of our conversations, ongoing work, and what matters to you.", glows: true) {
            Image(systemName: "square.3.stack.3d").font(.system(size: 36, weight: .ultraLight)).foregroundStyle(Theme.accentBright).frame(width: 56)
        }
        LinkRow(.fullSummary, icon: "text.alignleft", title: "Read the full summary", detail: "Everything written out, part by part").surface()
        SectionHeading(title: "Current Summary", actionTitle: isRefreshing ? "Updating…" : staleCount > 0 ? "Update now" : nil) { refresh() }
        if shown.isEmpty {
            SurfaceCard {
                SmithText("Nothing yet. \(companion) remembers what comes up as you talk, and anything you ask them to.", .detail)
            }
        } else {
            RowGroup {
                ForEach(shown, id: \.section) { item in
                    // Each part opens to the memories behind it, to review, change or delete. A part being
                    // rewritten keeps its last text meanwhile; it never vanishes
                    LinkRow(.memorySection(item.section), icon: Self.icon(for: item.section), title: item.section.title(name: companion, user: SmithContext.userName(store.snapshot)),
                            detail: Self.detail(for: item, isRefreshing: isRefreshing))
                }
            }
        }
        if let summaryProblem = app.brain.summaryProblem, staleCount > 0 {
            SmithText(summaryProblem + " Tap Update now to try again.", .caption)
        }
        if let updatedAt = store.memorySummary.updatedAt(store.aboutYou) {
            SmithText("Updated \(updatedAt.formatted(date: .abbreviated, time: .shortened))", .caption)
        }
        ActionRow(icon: "bubble.left", title: "Recent Conversations", detail: conversationRange) { tab = .history }
            .surface()
        RowGroup {
            ToggleRow(title: "Memory", detail: "\(companion) remembers what matters and brings it up", isOn: store.setting(\.memoryEnabled))
            ToggleRow(title: "Learn on its own", detail: "Off: \(companion) only remembers what you ask",
                      isOn: Binding(get: { !store.aboutYou.paused }, set: { store.aboutYou.paused = !$0 }))
                .disabled(!store.settings.memoryEnabled)
        }
        MemorySourcesCard()
        SmithText("The summary is written from everything \(companion) has to go on: its saved memories, your \(MemorySummary.recentEntryLimit) most recent entries in topics shared with AI, your recent conversations and what you chose in Settings. Tap a part of the summary to review, change or delete the memories behind it. Every memory, conversation summary, letter and reminder is also an entry in the Chronicles topic “\(SmithTopics.aiMemory)”; changes made either place are kept in both.", .caption)
        Button("Clear everything") { confirmClear = true }.buttonStyle(.tap).font(Theme.openSans(15, .medium)).foregroundStyle(Theme.rose)
    }

    private var conversationRange: String {
        let summaries = app.store.conversations
        guard let newest = summaries.map(\.updatedAt).max(), let oldest = summaries.map(\.updatedAt).min() else { return "No conversations kept yet" }
        let style = Date.FormatStyle().month(.abbreviated).day()
        return "\(summaries.count) summaries · \(oldest.formatted(style)) – \(newest.formatted(style))"
    }

    private func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task { await app.brain.refreshMemorySummary(); isRefreshing = false }
    }

    /// What a part of the summary shows: its text (the last written, while it is being rewritten), with
    /// the interests chosen in Settings under Interests.
    private static func detail(for item: MemorySummary.Cache.Shown, isRefreshing: Bool) -> String {
        let count = "\(item.memoryCount) memor\(item.memoryCount == 1 ? "y" : "ies")"
        var parts: [String] = []
        // What was written, then what they chose in Settings for this part, as they chose it
        if let text = item.fullText { parts.append(text) }
        if !item.isCurrent {
            parts.append(item.text == nil ? (isRefreshing ? "Being written from \(count)…" : "\(count), waiting to be written up.")
                                          : (isRefreshing ? "Being brought up to date…" : "Waiting to be brought up to date."))
        }
        return parts.joined(separator: "\n")
    }

    private static func icon(for section: MemorySummary.Section) -> String {
        switch section {
        case .background: "person.text.rectangle"
        case .personality: "heart"
        case .interests: "sparkles"
        case .preferences: "slider.horizontal.3"
        case .interaction: "bubble.left"
        case .endeavors: "clock"
        case .circumstances: "circle.dashed"
        case .details: "list.bullet"
        case .shared: "star"
        case .companion: "circle.circle"
        }
    }

    // MARK: tags

    @ViewBuilder private var tags: some View {
        let counted = Dictionary(grouping: app.store.aboutYou.facts.flatMap(\.allTags), by: { $0.lowercased() })
            .map { (tag: $0.key, count: $0.value.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.tag < $1.tag }
        if counted.isEmpty {
            SurfaceCard { SmithText("No tags yet. Each memory is tagged with what kind it is and what it is about.", .detail) }
        } else {
            FlowLayout(spacing: Theme.Space.small) {
                ForEach(counted, id: \.tag) { item in
                    HStack(spacing: 6) { Text(verbatim: item.tag); Text(verbatim: "\(item.count)").foregroundStyle(Theme.dim) }
                        .font(Theme.openSans(14, .medium)).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 14).frame(height: 36)
                        .background(Theme.accentWash, in: Capsule())
                }
            }
        }
    }

    // MARK: history

    @ViewBuilder private var history: some View {
        let summaries = app.store.conversations.sorted { $0.updatedAt > $1.updatedAt }
        if summaries.isEmpty {
            SurfaceCard { SmithText("No conversations kept yet. A summary is kept when a conversation pauses.", .detail) }
        } else {
            // One panel, a line between conversations
            RowGroup {
                ForEach(summaries) { summary in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            SmithText(summary.updatedAt.formatted(date: .abbreviated, time: .shortened), .detail)
                            Spacer()
                            IconButton(systemName: "trash", label: "Delete this summary", tint: Theme.soft) { app.store.deleteConversation(summary.id) }
                        }
                        SmithText(summary.text, .body, color: Theme.soft).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
