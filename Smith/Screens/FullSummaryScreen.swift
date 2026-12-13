import SwiftUI
import SmithCore

/// The full summary, to read: every part of what the companion knows, each with its complete
/// text, top to bottom. Nothing to manage here; the memories behind a part (to change or delete)
/// are one tap away, under it. It is brought up to date when the page opens, and a part being
/// rewritten keeps its last text meanwhile.
struct FullSummaryScreen: View {
    @Environment(AppModel.self) private var app
    @State private var isRefreshing = false

    var body: some View {
        let store = app.store
        let companion = CompanionName.resolved(store.settings.name)
        let user = SmithContext.userName(store.snapshot)
        let shown = store.memorySummary.shown(store.aboutYou, hasMaterial: store.settings.memoryEnabled, chosen: app.brain.chosenInSettings)
        let written = shown.filter { item in item.fullText != nil }
        let waiting = shown.filter { item in item.fullText == nil }
        let pending = shown.contains { item in !item.isCurrent }
        ScreenTemplate(title: "Full Summary", showsBack: true) {
            SectionHeading(title: "What \(companion) knows", actionTitle: isRefreshing ? "Updating…" : "Update now") { refresh(rebuildAll: true) }
            if written.isEmpty {
                SurfaceCard {
                    SmithText(isRefreshing || !waiting.isEmpty
                              ? "The summary is being written. It appears here part by part."
                              : "Nothing yet. The summary is written from what you keep in Chronicles and what comes up as you talk.", .detail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            ForEach(written, id: \.section) { item in
                SurfaceCard {
                    VStack(alignment: .leading, spacing: Theme.Space.small) {
                        SmithText(item.section.title(name: companion, user: user), .widgetTitle)
                        Text(verbatim: item.fullText ?? "")
                            .font(Theme.openSans(17)).foregroundStyle(Theme.planText).lineSpacing(6)
                            .multilineTextAlignment(.leading).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        if !item.isCurrent {
                            SmithText(isRefreshing ? "Being brought up to date…" : "Waiting to be brought up to date.", .caption)
                        }
                        // To this part on its own: its text, and the memories saved under it to change or delete
                        NavigationLink(value: Route.memorySection(item.section)) {
                            SmithText(item.memoryCount > 0 ? "Edit this part (\(item.memoryCount) saved memor\(item.memoryCount == 1 ? "y" : "ies"))" : "Open this part",
                                      .caption, color: Theme.planAccent)
                        }
                        .buttonStyle(.tap)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if !waiting.isEmpty, !written.isEmpty {
                SmithText((isRefreshing ? "Being written: " : "Still to be written: ")
                          + waiting.map { item in item.section.title(name: companion, user: user) }.joined(separator: ", ") + ".", .caption)
            }
            if let problem = app.brain.summaryProblem, pending {
                SmithText(problem + " Tap Update now to try again.", .caption)
            }
            if let updatedAt = store.memorySummary.updatedAt(store.aboutYou) {
                SmithText("Updated \(updatedAt.formatted(date: .abbreviated, time: .shortened))", .caption)
            }
        }
        .task { refresh() }
    }

    /// Opening the page catches up what is out of date; Update now writes every part again.
    private func refresh(rebuildAll: Bool = false) {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task { await app.brain.refreshMemorySummary(rebuildAll: rebuildAll); isRefreshing = false }
    }
}
