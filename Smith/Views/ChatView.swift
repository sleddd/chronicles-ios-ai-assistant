import SwiftUI
import SmithCore

/// Both chat bubbles, theirs and Smith's: glass, like the stats card — a faint
/// tint over a light frosted material, so the background shows through — with a
/// hairline edge. Generously rounded, except the bottom corner on the speaker's side.
enum ChatBubbleStyle {
    static let edge = Color.white.opacity(0.09)
    /// How far the rows of icons under a bubble sit in from its outer edge.
    static let rowInset: CGFloat = 22

    static func shape(mine: Bool) -> UnevenRoundedRectangle {
        let round: CGFloat = 24, tail: CGFloat = 6
        return UnevenRoundedRectangle(topLeadingRadius: round, bottomLeadingRadius: mine ? round : tail,
                                      bottomTrailingRadius: mine ? tail : round, topTrailingRadius: round, style: .continuous)
    }
}

extension View {
    /// Light glass for their messages, dark glass for Smith's: both let the background show through.
    func glassBubble(dark: Bool = false) -> some View {
        let shape = ChatBubbleStyle.shape(mine: !dark)
        return background(dark ? Color.black.opacity(0.28) : Color.white.opacity(0.09), in: shape)
            .background(.ultraThinMaterial.opacity(dark ? 0.35 : 0.5), in: shape)
            .overlay(shape.stroke(dark ? Color.white.opacity(0.06) : ChatBubbleStyle.edge))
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
    /// Room at the left and right of the bubbles.
    var sidePadding: CGFloat = 76
    /// Their latest message while it is being edited in its bubble (nil: not editing).
    @State private var rewrite: String?
    /// The pointer is over their latest message (Mac): its copy, edit and delete show.
    @State private var hoveringMine = false
    @FocusState private var rewriteFocused: Bool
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
                        // Thinking: shown until his first words arrive, and again whenever he is using a tool
                        if brain.isThinking, brain.workingOn != nil || brain.latestReplyID == nil {
                            ThinkingBubble(doing: brain.workingOn)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .transition(.opacity)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    // Within the page's width, with room at both sides, and a gap under the tabs before the first bubble
                    .frame(maxWidth: HomeView.contentWidth)
                    .padding(.horizontal, sidePadding).padding(.top, 36).padding(.bottom, 16)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: brain.lines) { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                // The working sign comes in under the last line: follow it too
                .onChange(of: brain.isThinking) { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    private func startRewrite(_ text: String) {
        rewrite = text
        rewriteFocused = true
    }

    /// The edited message replaces the latest one (and the answer to it), and is sent.
    private func resend() {
        guard let text = rewrite?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
        rewrite = nil
        app.resendLast(text)
    }

    @ViewBuilder private func row(_ line: ChatLine) -> some View {
        switch line.who {
        case .you:
            let isLast = line.id == app.brain.lastTurnLineID
            VStack(alignment: .trailing, spacing: 14) {
                let rewriting = isLast && rewrite != nil
                HStack {
                    Spacer(minLength: 50)
                    if rewriting {
                        // Edited where it stands: the chat stays as it is until it is sent again
                        TextField("", text: Binding(get: { rewrite ?? "" }, set: { rewrite = $0 }), axis: .vertical)
                            .textFieldStyle(.plain).font(Theme.rounded(17, .regular)).foregroundStyle(Theme.soft)
                            .lineSpacing(6).lineLimit(1...16)
                            .focused($rewriteFocused)
                            .onSubmit { resend() }
                            #if os(macOS)
                            .onExitCommand { rewrite = nil }
                            #endif
                            .accessibilityLabel("Your message")
                            .padding(.horizontal, 22).padding(.vertical, 18)
                            .glassBubble()
                    } else {
                        Text(line.text).font(Theme.rounded(17, .regular)).foregroundStyle(Theme.soft)
                            .lineSpacing(6).textSelection(.enabled)
                            .padding(.horizontal, 22).padding(.vertical, 18)
                            .glassBubble()
                    }
                }
                if rewriting {
                    HStack(spacing: 14) {
                        Button { rewrite = nil } label: { Label("Cancel", systemImage: "xmark") }
                        Button { resend() } label: { Label("Send", systemImage: "arrow.up") }
                            .foregroundStyle(Theme.teal)
                            .disabled((rewrite ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .buttonStyle(.tap).font(Theme.rounded(11, .medium)).foregroundStyle(Theme.faint)
                    .padding(.trailing, ChatBubbleStyle.rowInset)
                } else if isLast {
                    // The latest message can be fixed and sent again, or removed
                    HStack(spacing: 18) {
                        CopyButton(text: line.text, compact: true, what: "Copy")
                        Button { startRewrite(line.text) } label: { Image(systemName: "pencil") }
                            .help("Edit and send again").accessibilityLabel("Edit and send again")
                        Button { app.deleteLast() } label: { Image(systemName: "trash") }
                            .help("Delete").accessibilityLabel("Delete")
                    }
                    .buttonStyle(.tap).font(.system(size: 13)).foregroundStyle(Theme.faint)
                    .padding(.trailing, ChatBubbleStyle.rowInset)
                    // Mac: shown while the pointer is over the message (their place is kept, so
                    // nothing moves). iPad has no pointer to rely on: always shown.
                    #if os(macOS)
                    .opacity(hoveringMine ? 1 : 0)
                    #endif
                }
            }
            .contentShape(Rectangle())
            .onHover { over in if isLast { hoveringMine = over } }
            .contextMenu {
                if isLast {
                    Button("Edit and send again") { startRewrite(line.text) }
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
                        .font(Theme.rounded(17)).foregroundStyle(Theme.soft).lineSpacing(7).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 22).padding(.vertical, 20)
                        .glassBubble(dark: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { bubbleWidths[line.id] = $0 }
                    Spacer(minLength: 40)
                }
                // Hear it again (loading while the voice is made, Stop while it plays)
                let mine = replayingID == line.id
                let isLatest = line.id == app.brain.latestReplyID
                let controls = HStack(spacing: 18) {
                    CopyButton(text: line.text, compact: true, what: "Copy")
                    HearButton(busy: mine && app.voice.state == .speaking, loading: mine && app.voice.preparing, compact: true) {
                        replayingID = line.id
                        app.voice.preview(app.smithSpeaker, text: line.text)
                    } stop: { app.voice.stopSpeaking() }
                    .foregroundStyle(mine && app.voice.state == .speaking ? Theme.teal : Theme.faint)
                    .help("Hear it again")
                    if isLatest && app.brain.canRegenerate {
                        Button { Task { await app.brain.regenerate() } } label: { Image(systemName: "arrow.clockwise") }
                            .help("Regenerate: answer again, differently").accessibilityLabel("Regenerate")
                    }
                    // More: edit or delete the latest exchange
                    if isLatest, !app.brain.isThinking {
                        Menu {
                            // Their message that this answers, if they said one (a briefing answers nothing)
                            if let mine = app.brain.lines.last(where: { $0.who == .you }), mine.id == app.brain.lastTurnLineID {
                                Button { startRewrite(mine.text) } label: { Label("Edit my message", systemImage: "pencil") }
                            }
                            Button(role: .destructive) { app.deleteLast() } label: { Label("Delete", systemImage: "trash") }
                        } label: {
                            Image(systemName: "ellipsis").frame(width: 20, height: 16).contentShape(Rectangle())
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .help("More").accessibilityLabel("More")
                    }
                }
                .buttonStyle(.tap).font(.system(size: 13)).foregroundStyle(Theme.faint)
                // One row of icons: copy, hear it, regenerate, more, then the arrow that opens what was sent (below)
                // No wider than the bubble above, set in at both ends so the row sits under it
                let rowWidth = bubbleWidths[line.id].map { max(0, $0 - ChatBubbleStyle.rowInset * 2) }
                Group {
                    if let sent = line.sent {
                        SentDisclosure(info: sent) { controls }
                    } else {
                        controls
                    }
                }
                .frame(width: rowWidth, alignment: .leading)
                .padding(.leading, ChatBubbleStyle.rowInset)
            }
            // Room under the hear / regenerate row before the next bubble
            .padding(.bottom, 14)
        case .note:
            Caption(line.text, size: 9, color: Theme.faint)
        case .resources:
            ResourcesCard(kind: line.kind, urgent: app.safety.pinned)
        case .dayList:
            DayListCard(sections: line.list)
        }
    }
}

/// Where Smith's reply will be, while he is still thinking: three dots that rise and fall
/// in turn, what he is doing, and (once it has been a while) how long it has been.
struct ThinkingBubble: View {
    /// The tool he is using, in words; nil while he is simply thinking.
    let doing: String?
    @State private var began = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: reduceMotion)) { tl in
            let t = tl.date.timeIntervalSince(began)
            HStack(spacing: 12) {
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { i in
                        // Each dot a third of a beat behind the one before
                        let wave = reduceMotion ? 0.5 : (sin(t * 4.2 - Double(i) * 0.9) + 1) / 2
                        Circle().fill(Theme.teal.opacity(0.35 + 0.65 * wave))
                            .frame(width: 7, height: 7)
                            .offset(y: -3 * wave)
                    }
                }
                Text(label(seconds: Int(t))).font(Theme.rounded(14)).foregroundStyle(Theme.dim)
                    .monospacedDigit().contentTransition(.numericText())
            }
            .padding(.horizontal, 22).padding(.vertical, 18)
            .glassBubble(dark: true)
        }
        .onAppear { began = Date() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(doing ?? "Thinking")
    }

    private func label(seconds: Int) -> String {
        let what = doing ?? "Thinking"
        // The count appears only when the wait is long enough to wonder about
        return seconds >= 5 ? "\(what) · \(seconds)s" : what
    }
}
