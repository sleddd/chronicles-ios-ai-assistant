import SwiftUI
import SmithCore

/// Both chat bubbles, theirs and Smith's: glass, like the stats card — a faint
/// tint over a light frosted material, so the background shows through — with
/// a hairline edge, rounded, no point.
enum ChatBubbleStyle {
    static let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    static let edge = Color.white.opacity(0.09)
}

extension View {
    /// Light glass for their messages, dark glass for Smith's: both let the background show through.
    func glassBubble(dark: Bool = false) -> some View {
        background(dark ? Color.black.opacity(0.28) : Color.white.opacity(0.09), in: ChatBubbleStyle.shape)
            .background(.ultraThinMaterial.opacity(dark ? 0.35 : 0.5), in: ChatBubbleStyle.shape)
            .overlay(ChatBubbleStyle.shape.stroke(dark ? Color.white.opacity(0.06) : ChatBubbleStyle.edge))
    }
}

/// The pills under an answer ("will remember", "Changed … · Undo"): faded like
/// Smith's own bubble, so they sit back while their text still reads.
enum ChatPill {
    static let fill = Color.white.opacity(0.07)
    static let edge = Color.white.opacity(0.05)
}

/// Same background; your messages are white pills on the right, Smith's are plain text with a thin accent bar.
struct ChatView: View {
    @Environment(AppModel.self) private var app
    @State private var editing: Fact?
    /// The reply being heard again.
    @State private var replayingID: UUID?
    /// Each of Smith's bubbles' width, so the row under it stays within its edges.
    @State private var bubbleWidths: [UUID: CGFloat] = [:]

    var body: some View {
        let brain = app.brain
        VStack(spacing: 0) {
            // An urgent sign: help stays pinned at the top while the chat goes on
            if app.safety.pinned {
                ResourcesCard(kind: app.safety.lastKind, urgent: true, compact: true).padding(.top, 6)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(brain.lines) { line in row(line).id(line.id) }
                        // Working: a spinner, and what it's doing when it's using a tool
                        if brain.isThinking {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                if let w = brain.workingOn { Caps(w, size: 9) }
                            }
                            .padding(.leading, 14)
                        }
                        // The fact as it is now (it may have been edited since Smith noted it)
                        ForEach(brain.noted) { f in notedPill(app.store.aboutYou.facts.first { $0.id == f.id } ?? f) }
                        UndoChips()
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    // A good gap under the tabs before the first bubble
                    .padding(.horizontal, 22).padding(.top, 48).padding(.bottom, 16)
                }
                .onChange(of: brain.lines) { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                // The working sign and the "will remember" pills come in under the last line: follow them too
                .onChange(of: brain.isThinking) { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: brain.noted.count) { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
        .sheet(item: $editing) { f in FactEditor(fact: f).environment(\.pageClose, nil) }
    }

    @ViewBuilder private func row(_ line: ChatLine) -> some View {
        switch line.who {
        case .you:
            let isLast = line.id == app.brain.lastTurnLineID
            VStack(alignment: .trailing, spacing: 6) {
                HStack {
                    Spacer(minLength: 50)
                    Text(line.text).font(Theme.rounded(15, .regular)).foregroundStyle(Theme.soft)
                        .lineSpacing(5).textSelection(.enabled)
                        .padding(.horizontal, 16).padding(.vertical, 16)
                        .glassBubble()
                }
                if isLast {
                    // The latest message can be taken back: to fix and send again, or gone
                    HStack(spacing: 14) {
                        Button { app.editLast() } label: { Label("Edit", systemImage: "pencil") }
                        Button { app.deleteLast() } label: { Label("Delete", systemImage: "trash") }
                    }
                    .buttonStyle(.plain).font(Theme.rounded(11, .medium)).foregroundStyle(Theme.faint)
                }
            }
            .contextMenu {
                if isLast {
                    Button("Edit and send again") { app.editLast() }
                    Button("Delete", role: .destructive) { app.deleteLast() }
                }
                Button("Start over") { app.startOver() }
            }
        case .smith:
            // The same see-through bubble as theirs, no point; emotes in soft italics
            // (a little room between the bubble and the hear / regenerate row under it)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    emoteText(line.text, emote: Theme.dim)
                        .font(Theme.rounded(16)).foregroundStyle(Theme.soft).lineSpacing(7).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16).padding(.vertical, 18)
                        .glassBubble(dark: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { bubbleWidths[line.id] = $0 }
                    Spacer(minLength: 40)
                }
                // Hear it again (loading while the voice is made, Stop while it plays)
                let mine = replayingID == line.id
                let controls = HStack(spacing: 18) {
                    HearButton(busy: mine && app.voice.state == .speaking, loading: mine && app.voice.preparing, compact: true) {
                        replayingID = line.id
                        app.voice.preview(app.smithSpeaker, text: line.text)
                    } stop: { app.voice.stopSpeaking() }
                    .font(.system(size: 13))
                    .foregroundStyle(mine && app.voice.state == .speaking ? Theme.teal : Theme.faint)
                    .help("Hear it again")
                    if line.id == app.brain.lines.last?.id && app.brain.canRegenerate {
                        Button { Task { await app.brain.regenerate() } } label: {
                            HStack(spacing: 5) { Image(systemName: "arrow.clockwise"); Text("Regenerate") }
                                .font(Theme.rounded(12, .medium)).fixedSize()
                        }
                        .buttonStyle(.plain).foregroundStyle(Theme.faint)
                        .help("Answer again, differently")
                    }
                }
                // One row: hear it, regenerate, then "What was sent" to their right (its details open below)
                // No wider than the bubble above: from its left edge (inset 14) to its right edge
                // Inset 14 at both ends, so "Sent to …" sits fully under the bubble
                let rowWidth = bubbleWidths[line.id].map { max(0, $0 - 28) }
                Group {
                    if let sent = line.sent {
                        SentDisclosure(info: sent) { controls }
                    } else {
                        controls
                    }
                }
                .frame(width: rowWidth, alignment: .leading)
                .padding(.leading, 14)
            }
            // Room under the hear / regenerate row before the next bubble
            .padding(.bottom, 14)
        case .note:
            Caps(line.text, size: 9, color: Theme.faint)
        case .resources:
            ResourcesCard(kind: line.kind, urgent: app.safety.pinned)
        case .dayList:
            DayListCard(sections: line.list)
        }
    }

    private func notedPill(_ f: Fact) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(app.store.settings.name) will remember: \(f.text)").font(Theme.rounded(13, .regular)).foregroundStyle(Theme.soft)
                .lineSpacing(5).fixedSize(horizontal: false, vertical: true)
            Button("Edit") { editing = f }.buttonStyle(.plain).font(Theme.rounded(12, .medium)).foregroundStyle(Theme.violet)
            Button("Undo") { app.store.aboutYou.delete(f.id, marker: nil); app.brain.dismissNoted(f.id) }
                .buttonStyle(.plain).font(Theme.rounded(12, .medium)).foregroundStyle(Theme.dim)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(ChatPill.fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(ChatPill.edge))
    }
}
