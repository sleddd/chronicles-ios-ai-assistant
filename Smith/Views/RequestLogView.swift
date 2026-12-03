import SwiftUI
import SmithCore

/// Settings → Request log: what Smith sent to the AI and what came back, with
/// the watch words found in each reply and whether they were in anything Smith sent.
struct RequestLogView: View {
    @Environment(AppModel.self) private var app
    @State private var on = false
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
                Toggle("Record what \(name) sends and receives", isOn: Binding(get: { on }, set: { v in
                    on = v; RequestLogStore.isOn = v
                }))
                Text("Keeps the last \(RequestLog.shared.limit) requests on this device only: every prompt, memory and journal summary \(name) sent, and the reply, with the model that answered. Sealed like \(name)'s other personal files and never synced. Off by default.")
                    .font(Theme.rounded(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }

            SectionLabel("Watch words")
            GlassCard {
                Text("Each reply is checked for these, and you'll see whether the word was in anything \(name) sent. The checking happens on this device, and the words are never sent to the AI. They are kept with your settings.")
                    .font(Theme.rounded(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                WordList(words: words, prompt: "Add a word",
                         add: { w in app.store.updateSettings { $0.watchWords.append(w) } },
                         remove: { w in app.store.updateSettings { $0.watchWords.removeAll { $0 == w } } })
            }

            SectionLabel("Requests")
            HStack(spacing: 18) {
                Toggle("Only replies with a watch word", isOn: $onlyFlagged)
                Spacer()
                Button("Refresh", action: read).buttonStyle(.plain).foregroundStyle(Theme.violet)
                Button("Clear") { confirmClear = true }.buttonStyle(.plain).foregroundStyle(Theme.rose).disabled(scanned.isEmpty)
            }
            let shown = onlyFlagged ? scanned.filter { !$0.hits.isEmpty } : scanned
            if shown.isEmpty {
                Text(on ? "Nothing recorded yet. Talk to \(name), then come back and refresh." : "Switch recording on above to start.")
                    .font(Theme.rounded(13)).foregroundStyle(Theme.dim)
            }
            // Built as they scroll into view: each holds a whole prompt
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(shown, id: \.exchange.id) { item in row(item.exchange, item.hits) }
            }
        }
        .onAppear { on = RequestLogStore.isOn; read() }
        .onChange(of: words) { read() }
        // Locked: nothing recorded stays in this page's memory either
        .onChange(of: app.chronicles.isLocked) { _, locked in if locked { scanned = []; open = nil } }
        .onDisappear { scanned = [] }
        .alert("Clear the request log?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { RequestLogStore.clear(); scanned = [] }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Deletes every recorded request and reply on this device.") }
    }

    @ViewBuilder private func row(_ e: LoggedExchange, _ hits: [WatchHit]) -> some View {
        GlassCard {
            Button { open = open == e.id ? nil : e.id } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(e.date.formatted(date: .abbreviated, time: .standard)).font(Theme.rounded(13, .semibold))
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                            .rotationEffect(.degrees(open == e.id ? 90 : 0)).foregroundStyle(Theme.faint)
                            .accessibilityHidden(true)
                    }
                    Text(e.switchedModel ? "Asked \(e.requestedModel) · answered by \(e.answeredBy)" : "Model \(e.answeredBy)")
                        .font(Theme.rounded(12)).foregroundStyle(e.switchedModel ? Theme.rose : Theme.dim)
                    if e.fallback {
                        Text("The API switched to a fallback model during this reply.").font(Theme.rounded(12)).foregroundStyle(Theme.rose)
                    }
                    if let err = e.error { Text(err).font(Theme.rounded(12)).foregroundStyle(Theme.rose) }
                    ForEach(hits, id: \.word) { h in
                        Text(h.notSent
                             ? "“\(h.word)” ×\(h.inReply) in the reply. Not in anything Smith sent."
                             : "“\(h.word)” ×\(h.inReply) in the reply. Sent in: \(h.sentIn.joined(separator: ", ")).")
                            .font(Theme.rounded(12)).foregroundStyle(h.notSent ? Theme.rose : Theme.teal)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if open != e.id {
                        Text(e.reply).font(Theme.rounded(12)).foregroundStyle(Theme.faint).lineLimit(2)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Theme.text)
            .accessibilityValue(open == e.id ? "Open" : "Closed")

            if open == e.id {
                PromptViewer(title: "Reply") { e.reply }
                ForEach(Array(e.sent.enumerated()), id: \.offset) { _, part in
                    PromptViewer(title: "Sent · \(part.label)") { part.text }
                }
                ShareLink(item: transcript(e)) { Label("Share this exchange", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.plain).foregroundStyle(Theme.violet)
            }
        }
    }

    /// Reads the log as it is now and checks each reply for the watch words.
    private func read() {
        guard app.chronicles.isUnlocked else { scanned = []; return }
        let words = app.store.settings.watchWords
        scanned = RequestLog.shared.exchanges.map { (exchange: $0, hits: RequestLogScan.scan($0, words: words)) }
    }

    /// The whole exchange as plain text, for sharing with Anthropic or keeping.
    private func transcript(_ e: LoggedExchange) -> String {
        var out = "Smith request log\nTime: \(e.date.formatted(.iso8601))\nRequested model: \(e.requestedModel)\n"
        out += "Answered by: \(e.answeredModels.isEmpty ? "(not reported)" : e.answeredModels.joined(separator: " → "))\n"
        out += "Fallback during reply: \(e.fallback ? "yes" : "no")\nStop reason: \(e.stopReason ?? "-")\n"
        if let err = e.error { out += "Error: \(err)\n" }
        for p in e.sent { out += "\n===== SENT · \(p.label) =====\n\(p.text)\n" }
        out += "\n===== REPLY =====\n\(e.reply)\n"
        return out
    }
}
