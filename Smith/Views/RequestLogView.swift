import SwiftUI
import SmithCore

/// Settings → Request log: what Smith sent to the AI and what came back, with
/// the watch words found in each reply and whether they were in anything Smith sent.
struct RequestLogView: View {
    @Environment(AppModel.self) private var app
    @State private var isRecording = false
    /// The log as last read, each exchange with the watch words found in its reply. Read and
    /// scanned when the page opens, on Refresh and when the words change, not on every redraw.
    @State private var scanned: [(exchange: LoggedExchange, hits: [WatchHit])] = []
    @State private var onlyFlagged = false
    @State private var open: UUID?
    @State private var confirmClear = false

    var body: some View {
        let words = app.store.settings.watchWords
        GlassSheet(title: "Request log") {
            let name = app.store.settings.name
            GlassCard {
                Toggle("Record what \(name) sends and receives", isOn: Binding(get: { isRecording }, set: { recording in
                    isRecording = recording; RequestLogStore.isOn = recording
                }))
                Text("Keeps the last \(RequestLog.shared.limit) requests on this device only: every prompt, memory and journal summary \(name) sent, and the reply, with the model that answered. Sealed like \(name)'s other personal files and never synced. Off by default.")
                    .font(Theme.rounded(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }

            SectionLabel("Watch words")
            GlassCard {
                Text("Each reply is checked for these, and you'll see whether the word was in anything \(name) sent. The checking happens on this device, and the words are never sent to the AI. They are kept with your settings.")
                    .font(Theme.rounded(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                WordList(words: words, prompt: "Add a word",
                         add: { word in app.store.updateSettings { $0.watchWords.append(word) } },
                         remove: { word in app.store.updateSettings { settings in settings.watchWords.removeAll { $0 == word } } })
            }

            SectionLabel("Requests")
            HStack(spacing: 18) {
                Toggle("Only replies with a watch word", isOn: $onlyFlagged)
                Spacer()
                Button("Refresh", action: read).buttonStyle(.tap).foregroundStyle(Theme.planAccent)
                Button("Clear") { confirmClear = true }.buttonStyle(.tap).foregroundStyle(Theme.rose).disabled(scanned.isEmpty)
            }
            let shown = onlyFlagged ? scanned.filter { !$0.hits.isEmpty } : scanned
            if shown.isEmpty {
                Text(isRecording ? "Nothing recorded yet. Talk to \(name), then come back and refresh." : "Switch recording on above to start.")
                    .font(Theme.rounded(13)).foregroundStyle(Theme.dim)
            }
            // Built as they scroll into view: each holds a whole prompt
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(shown, id: \.exchange.id) { item in row(item.exchange, item.hits) }
            }
        }
        .onAppear { isRecording = RequestLogStore.isOn; read() }
        .onChange(of: words) { read() }
        // Locked: nothing recorded stays in this page's memory either
        .onChange(of: app.chronicles.isLocked) { _, locked in if locked { scanned = []; open = nil } }
        .onDisappear { scanned = [] }
        .alert("Clear the request log?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { RequestLogStore.clear(); scanned = [] }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Deletes every recorded request and reply on this device.") }
    }

    @ViewBuilder private func row(_ exchange: LoggedExchange, _ hits: [WatchHit]) -> some View {
        GlassCard {
            Button { open = open == exchange.id ? nil : exchange.id } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(exchange.date.formatted(date: .abbreviated, time: .standard)).font(Theme.rounded(13, .semibold))
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                            .rotationEffect(.degrees(open == exchange.id ? 90 : 0)).foregroundStyle(Theme.faint)
                            .accessibilityHidden(true)
                    }
                    Text(exchange.switchedModel ? "Asked \(exchange.requestedModel) · answered by \(exchange.answeredBy)" : "Model \(exchange.answeredBy)")
                        .font(Theme.rounded(12)).foregroundStyle(exchange.switchedModel ? Theme.rose : Theme.dim)
                    if exchange.fallback {
                        Text("The API switched to a fallback model during this reply.").font(Theme.rounded(12)).foregroundStyle(Theme.rose)
                    }
                    if let errorText = exchange.error { Text(errorText).font(Theme.rounded(12)).foregroundStyle(Theme.rose) }
                    ForEach(hits, id: \.word) { hit in
                        Text(hit.notSent
                             ? "“\(hit.word)” ×\(hit.inReply) in the reply. Not in anything Smith sent."
                             : "“\(hit.word)” ×\(hit.inReply) in the reply. Sent in: \(hit.sentIn.joined(separator: ", ")).")
                            .font(Theme.rounded(12)).foregroundStyle(hit.notSent ? Theme.rose : Theme.teal)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if open != exchange.id {
                        Text(exchange.reply).font(Theme.rounded(12)).foregroundStyle(Theme.faint).lineLimit(2)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.tap).foregroundStyle(Theme.text)
            .accessibilityValue(open == exchange.id ? "Open" : "Closed")

            if open == exchange.id {
                PromptViewer(title: "Reply") { exchange.reply }
                ForEach(Array(exchange.sent.enumerated()), id: \.offset) { _, part in
                    PromptViewer(title: "Sent · \(part.label)") { part.text }
                }
                ShareLink(item: transcript(exchange)) { Label("Share this exchange", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.tap).foregroundStyle(Theme.planAccent)
            }
        }
    }

    /// Reads the log as it is now and checks each reply for the watch words.
    private func read() {
        guard app.chronicles.isUnlocked else { scanned = []; return }
        let words = app.store.settings.watchWords
        scanned = RequestLog.shared.exchanges.map { exchange in (exchange: exchange, hits: RequestLogScan.scan(exchange, words: words)) }
    }

    /// The whole exchange as plain text, for sharing with Anthropic or keeping.
    private func transcript(_ exchange: LoggedExchange) -> String {
        var transcriptText = "Smith request log\nTime: \(exchange.date.formatted(.iso8601))\nRequested model: \(exchange.requestedModel)\n"
        transcriptText += "Answered by: \(exchange.answeredModels.isEmpty ? "(not reported)" : exchange.answeredModels.joined(separator: " → "))\n"
        transcriptText += "Fallback during reply: \(exchange.fallback ? "yes" : "no")\nStop reason: \(exchange.stopReason ?? "-")\n"
        if let errorText = exchange.error { transcriptText += "Error: \(errorText)\n" }
        for part in exchange.sent { transcriptText += "\n===== SENT · \(part.label) =====\n\(part.text)\n" }
        transcriptText += "\n===== REPLY =====\n\(exchange.reply)\n"
        return transcriptText
    }
}
