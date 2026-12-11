import SwiftUI
import SmithCore

/// Settings → Your devices: Smith's memories, letters and summaries live in Chronicles.
struct SettingsDevicesCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        GlassCard(title: "Your devices") {
            Text("Memories, conversation summaries, letters, reminders and records of plan changes are kept in Chronicles, sealed with your Chronicles key, so every device you sign in on has the same ones.")
                .font(Theme.rounded(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            Text("In Chronicles they're all in the topic “\(SmithTopics.aiMemory)”, told apart by their tags. You can search, edit and delete them there.")
                .font(Theme.rounded(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            let topicsLeft = app.chronicles.cloud.legacyLeft.sorted { $0.key < $1.key }
            let empty = topicsLeft.filter { $0.value == 0 }.map(\.key)
            let waiting = topicsLeft.filter { $0.value > 0 }
            let theirs = app.chronicles.cloud.legacyTheirs.filter { $0.value > 0 }.sorted { $0.key < $1.key }
            if !theirs.isEmpty {
                Text("Entries you wrote yourself can only be moved by you: " + theirs.map { topic in "\(topic.value) in “\(topic.key)”" }.joined(separator: ", ")
                     + ". Move them to “\(SmithTopics.aiMemory)” in Chronicles; a tag such as “letter” or “reminder” tells \(app.store.settings.name) what each one is.")
                    .font(Theme.rounded(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            if !waiting.isEmpty {
                Text("Still moving to “\(SmithTopics.aiMemory)”: " + waiting.map { topic in "\(topic.value) in “\(topic.key)”" }.joined(separator: ", ") + ".")
                    .font(Theme.rounded(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            if !empty.isEmpty {
                Text("Empty now, so you can delete \(empty.count == 1 ? "it" : "them") in Chronicles: " + empty.map { "“\($0)”" }.joined(separator: ", ")
                     + ". Entries you keep from AI aren't seen or moved, so check \(empty.count == 1 ? "it's" : "they're") empty there first.")
                    .font(Theme.rounded(13)).foregroundStyle(Theme.teal).fixedSize(horizontal: false, vertical: true)
            }
            if let lastProblem = app.chronicles.cloud.lastProblem {
                Text("Last sync problem: \(lastProblem)").font(Theme.rounded(12)).foregroundStyle(Theme.rose)
            }
            Button(app.chronicles.syncing ? "Syncing…" : "Sync now") { Task { await app.chronicles.refresh() } }
                .buttonStyle(.tap).foregroundStyle(Theme.planAccent).disabled(app.chronicles.syncing)
        }
    }
}
