import SwiftUI
import SmithCore

/// What each reply may recall when it fits (saved memories, past conversations, their Chronicles
/// entries), and dreaming: going back over everything remembered, on its own now and then or now
/// with Dream now, with what the last dream did.
struct MemorySourcesCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var store = app.store
        let companion = CompanionName.resolved(store.settings.name)
        let memoryOn = store.settings.memoryEnabled
        RowGroup {
            ToggleRow(title: "Reference saved memories", detail: "Facts, preferences and insights \(companion) keeps, brought in when they fit",
                      isOn: store.setting(\.referenceSavedMemories))
            ToggleRow(title: "Reference chat history", detail: "Your past conversations, when they bear on what you're saying",
                      isOn: store.setting(\.referenceChatHistory))
            ToggleRow(title: "Reference Chronicles entries", detail: "Your entries in topics shared with AI, when they fit",
                      isOn: store.setting(\.referenceChroniclesEntries))
            ToggleRow(title: "Save chats to Chronicles", detail: "Each chat's transcript goes to your Journal when it closes, tagged “saved chat”",
                      isOn: store.setting(\.saveChatsToChronicles))
        }
        .disabled(!memoryOn)
        ActionRow(icon: "moon.stars", title: app.brain.dreaming ? "Dreaming…" : "Dream now", detail: dreamDetail, accessory: .none) {
            Task { await app.brain.dream(asked: true) }
        }
        .surface()
        .disabled(!memoryOn || app.brain.dreaming)
        Caption("Dreaming goes back over everything \(companion) remembers: it merges duplicates, retires what's no longer true, brings wording up to date and notices patterns. It also happens on its own about once a week.",
                size: 11, color: Theme.faint)
    }

    private var dreamDetail: String {
        guard let report = app.store.settings.lastDream else { return "Never yet" }
        return "Last: \(report.date.formatted(date: .abbreviated, time: .shortened)). \(report.summary)"
    }
}
