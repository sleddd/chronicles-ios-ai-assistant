import SwiftUI
import SmithCore

/// Me: what Smith remembers and understands, as a summary written from his memories.
/// The memories themselves are in Chronicles (AI Memory), to search, edit and delete there.
struct AboutYouView: View {
    @Environment(AppModel.self) private var app
    @State private var confirmClear = false
    @State private var refreshing = false

    var body: some View {
        @Bindable var store = app.store
        let name = store.settings.name
        let current = store.memorySummary.current(store.aboutYou)
        let stale = store.memorySummary.stale(store.aboutYou)
        GlassSheet(title: "Memory") {
            Text("What \(name) remembers and understands about you.")
                .font(Theme.rounded(14)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 18) {
                Toggle("Memory", isOn: store.setting(\.memoryEnabled))
                    .toggleStyle(.switch).font(Theme.rounded(12)).fixedSize()
                Toggle("Learn on its own", isOn: Binding(get: { !store.aboutYou.paused }, set: { store.aboutYou.paused = !$0 }))
                    .toggleStyle(.switch).font(Theme.rounded(12)).fixedSize()
                    .disabled(!store.settings.memoryEnabled)
                    .help("Off: \(name) only remembers what you ask him to.")
                Spacer()
            }
            .padding(.top, 10)

            if !store.settings.memoryEnabled {
                Text("Memory is off: \(name) doesn't remember anything new or bring up what he remembers.")
                    .font(Theme.rounded(13)).foregroundStyle(Theme.dim).padding(.top, 8)
            }

            ForEach(current, id: \.section) { item in
                SectionLabel(item.section.title(name: name, user: SmithContext.userName(app.store.snapshot)))
                Text(item.text).font(Theme.rounded(14)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
            if current.isEmpty && stale.isEmpty {
                Text("Nothing yet. \(name) remembers what comes up as you talk, and anything you ask him to.")
                    .foregroundStyle(Theme.dim).font(Theme.rounded(14)).padding(.top, 16)
            }

            HStack {
                if refreshing {
                    Caption("Updating the summary…", size: 9, color: Theme.faint)
                } else if !stale.isEmpty {
                    Caption("\(stale.count) section\(stale.count == 1 ? "" : "s") to update", size: 9, color: Theme.faint)
                    Button("Update now") { refresh() }.buttonStyle(.tap).foregroundStyle(Theme.planAccent).font(Theme.rounded(12, .medium))
                } else if let updatedAt = store.memorySummary.updatedAt(store.aboutYou) {
                    Caption("Updated \(updatedAt.formatted(date: .abbreviated, time: .shortened))", size: 9, color: Theme.faint)
                }
                Spacer()
            }
            .padding(.top, 14)

            if let tidiedAt = store.aboutYou.lastMaintained, let changes = store.aboutYou.lastMaintenance {
                Caption("Tidied \(tidiedAt.formatted(date: .abbreviated, time: .omitted)): " + (changes.isEmpty ? "nothing needed changing." : changes.joined(separator: " ")),
                        size: 9, color: Theme.faint)
                    .padding(.top, 4)
            }

            SectionLabel("Manage memories in Chronicles")
            Text("Every memory, conversation summary, letter and reminder is an entry in the Chronicles topic “\(SmithTopics.aiMemory)”, with its tags, dates and links. Search, edit, retag or delete them there; \(name) and this summary follow. You can also just tell \(name) to remember, correct or forget something.")
                .font(Theme.rounded(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)

            Button("Clear everything") { confirmClear = true }.buttonStyle(.tap).foregroundStyle(Theme.rose).font(Theme.rounded(13, .medium)).padding(.top, 24)
        }
        .task { if !stale.isEmpty { refresh() } }
        .alert("Clear everything \(name) remembers?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { store.aboutYou.clearAll(); store.clearConversations(); store.memorySummary = MemorySummary.Cache() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This deletes every memory and conversation summary on this device and, after the next sync, in Chronicles. Letters and reminders stay.") }
    }

    private func refresh() {
        guard !refreshing else { return }
        refreshing = true
        Task { await app.brain.refreshMemorySummary(); refreshing = false }
    }
}
