import SwiftUI
import SmithCore

/// Both chat bubbles, theirs and Smith's: glass, like the stats card — a faint
/// tint over a light frosted material, so the background shows through — with a
/// hairline edge. Generously rounded, except the bottom corner on the speaker's side.
enum ChatBubbleStyle {
    static let edge = Color.white.opacity(0.09)
    /// How far the rows of icons under a bubble sit in from its outer edge.
    static let rowInset: CGFloat = 22
    /// Smith himself (the orb) beside his current bubble, and the room kept for him by every
    /// one of his bubbles, so they line up whether he is beside them or not.
    static let orbSize: CGFloat = 30
    static let orbGutter: CGFloat = 44
    /// Emoji, in a reply or as a reaction, softened to sit with the dark glass rather than glare.
    /// (Applied to whole bubbles: their text is white, so only the emoji change.)
    static let emojiSaturation: Double = 0.55
    static let emojiOpacity: Double = 0.85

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


/// Same background; your messages are white pills on the right, Smith's are plain text with a thin accent bar.
struct ChatView: View {
    @Environment(AppModel.self) private var app
    /// Room at the left and right of the bubbles.
    var sidePadding: CGFloat = 76
    /// In the chat panel under the name tag: smaller text, no orb beside the replies (the panel's
    /// header has it), and the replies tinted violet.
    var compact = false
    /// The room kept at the left of his bubbles for the orb beside the current one.
    private var gutter: CGFloat { compact ? 0 : ChatBubbleStyle.orbGutter }
    /// Their latest message while it is being edited in its bubble (nil: not editing).
    @State private var rewrite: String?
    /// The pointer is over their latest message (Mac): its copy, edit and delete show.
    @State private var hoveringMine = false
    @FocusState private var rewriteFocused: Bool
    /// The reply being heard again.
    @State private var replayingID: UUID?

    var body: some View {
        let brain = app.brain
        VStack(spacing: 0) {
            // An urgent sign: help stays pinned at the top while the chat goes on
            if app.safety.pinned {
                ResourcesCard(kind: app.safety.lastKind, urgent: true, compact: true).padding(.top, 6)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    // Lazy: only the bubbles on screen are laid out, however long the conversation
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(brain.lines) { line in row(line).id(line.id) }
                        // Thinking: shown until his first words arrive, and again whenever he is using a tool
                        if thinkingShown {
                            // At the left edge, where he sits beside a reply; shown in place, with no
                            // animation (one under way, the scroll's, would slide it in)
                            ThinkingBubble(doing: brain.workingOn)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .transaction { $0.animation = nil }
                        }
                        UndoChips()
                            .padding(.leading, gutter)
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    // Within the page's width, with room at both sides, and a gap under the tabs before the first bubble
                    .frame(maxWidth: HomeView.contentWidth)
                    .padding(.horizontal, sidePadding).padding(.top, compact ? 12 : 36).padding(.bottom, compact ? 12 : 16)
                    .frame(maxWidth: .infinity)
                }
                // A new line slides into view; the reply being written follows its words without
                // an animation for every one
                .onChange(of: brain.lines.count) { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: brain.lines.last?.text) { proxy.scrollTo("bottom", anchor: .bottom) }
                // The working sign comes in under the last line: follow it too
                .onChange(of: brain.isThinking) { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: app.chronicles.undoables) { before, after in
                    if after.contains(where: { item in !before.contains(where: { $0.id == item.id }) }) {
                        withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    /// Emoji for reacting to one of Smith's messages, and a way to take a reaction back.
    static let reactions = ["❤️", "😂", "👍", "😮", "😢", "🙏", "🔥", "👎"]

    @ViewBuilder private func reactionMenu(_ line: ChatLine) -> some View {
        ForEach(Self.reactions, id: \.self) { emoji in
            Button { app.brain.react(to: line.id, with: line.reaction == emoji ? nil : emoji) } label: {
                Text(line.reaction == emoji ? "\(emoji)  ✓" : emoji)
            }
        }
        if line.reaction != nil {
            Divider()
            Button("Remove reaction") { app.brain.react(to: line.id, with: nil) }
        }
    }

    /// Thinking: shown until his first words arrive, and again whenever he is using a tool.
    private var thinkingShown: Bool {
        app.brain.isThinking && (app.brain.workingOn != nil || app.brain.latestReplyID == nil)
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
                HStack(alignment: .bottom, spacing: 10) {
                    Spacer(minLength: 50)
                    if !rewriting { BubbleTime(sentAt: line.appearedAt) }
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
                            // Smith's reaction, on the bubble's top corner like one on a text message
                            .overlay(alignment: .topLeading) {
                                if let reaction = line.reaction {
                                    ReactionBadge(emoji: reaction).offset(x: -12, y: -16)
                                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                                }
                            }
                            .animation(.spring(response: 0.35, dampingFraction: 0.6), value: line.reaction)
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
            .onHover { isHovering in if isLast { hoveringMine = isHovering } }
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
            BubbleWithControls { bubbleWidth in
                HStack(alignment: .bottom, spacing: 0) {
                    // He sits beside his current bubble only (and beside the thinking bubble
                    // instead, while that shows); the others keep his place empty
                    if compact {
                        EmptyView()
                    } else if line.id == app.brain.latestReplyID && !thinkingShown {
                        SmithBeside()
                    } else {
                        Color.clear.frame(width: ChatBubbleStyle.orbGutter, height: 1)
                    }
                    ReplyText(blocks: EmoteText.formatted(lineID: line.id, text: line.text))
                        .font(Theme.rounded(compact ? 15 : 17)).foregroundStyle(compact ? Theme.text : Theme.soft)
                        .saturation(ChatBubbleStyle.emojiSaturation)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, compact ? 16 : 22).padding(.vertical, compact ? 12 : 20)
                        .background(compact ? Theme.violet.opacity(0.28) : Color.clear, in: ChatBubbleStyle.shape(mine: false))
                        .glassBubble(dark: !compact)
                        // Their reaction, on the bubble's top corner like one on a text message
                        .overlay(alignment: .topTrailing) {
                            if let reaction = line.reaction {
                                ReactionBadge(emoji: reaction).offset(x: 12, y: -16)
                                    .transition(.scale(scale: 0.3).combined(with: .opacity))
                            }
                        }
                        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: line.reaction)
                        .contextMenu { reactionMenu(line) }
                        .onGeometryChange(for: CGFloat.self) { geometry in geometry.size.width } action: { width in bubbleWidth.wrappedValue = width }
                    BubbleTime(sentAt: line.appearedAt).padding(.leading, 10)
                    Spacer(minLength: 40)
                }
            } controls: { rowWidth in
                // Hear it again (loading while the voice is made, Stop while it plays)
                let isReplaying = replayingID == line.id
                let isLatest = line.id == app.brain.latestReplyID
                let controls = HStack(spacing: 18) {
                    CopyButton(text: line.text, compact: true, what: "Copy")
                    // React with an emoji, as to a text message; he hears of it with their next message
                    Menu { reactionMenu(line) } label: {
                        Image(systemName: line.reaction == nil ? "face.smiling" : "face.smiling.inverse")
                            .frame(width: 20, height: 16).contentShape(Rectangle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("React").accessibilityLabel("React")
                    HearButton(busy: isReplaying && app.voice.state == .speaking, loading: isReplaying && app.voice.preparing, compact: true) {
                        replayingID = line.id
                        app.voice.preview(app.smithSpeaker, text: line.text)
                    } stop: { app.voice.stopSpeaking() }
                    .foregroundStyle(isReplaying && app.voice.state == .speaking ? Theme.teal : Theme.faint)
                    .help("Hear it again")
                    if isLatest && app.brain.canRegenerate {
                        Button { Task { await app.brain.regenerate() } } label: { Image(systemName: "arrow.clockwise") }
                            .help("Regenerate: answer again, differently").accessibilityLabel("Regenerate")
                    }
                    // More: edit or delete the latest exchange
                    if isLatest, !app.brain.isThinking {
                        Menu {
                            // Their message that this answers, if they said one (a briefing answers nothing)
                            if let myMessage = app.brain.lines.last(where: { $0.who == .you }), myMessage.id == app.brain.lastTurnLineID {
                                Button { startRewrite(myMessage.text) } label: { Label("Edit my message", systemImage: "pencil") }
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
                Group {
                    if let sent = line.sent {
                        SentDisclosure(info: sent) { controls }
                    } else {
                        controls
                    }
                }
                .frame(width: rowWidth, alignment: .leading)
                .padding(.leading, gutter + ChatBubbleStyle.rowInset)
            }
            // Room under the hear / regenerate row before the next bubble
            .padding(.bottom, 14)
        case .note:
            Caption(line.text, size: 9, color: Theme.faint)
        case .resources:
            // As in Chronicles' chat: a quiet note with Find resources, unless the sign was urgent
            if line.urgent {
                ResourcesCard(kind: line.kind, urgent: true)
            } else {
                SupportNotice(kind: line.kind)
            }
        case .dayList:
            DayListCard(sections: line.list)
        }
    }
}

/// One of Smith's bubbles with its row of icons under it, no wider than the bubble. The
/// bubble's width is kept here, in the row itself, so a reply being written redraws only
/// its own row rather than the whole chat.
private struct BubbleWithControls<BubbleRow: View, Controls: View>: View {
    /// The bubble's row; it reports the bubble's width through the binding it is given.
    @ViewBuilder let bubbleRow: (_ bubbleWidth: Binding<CGFloat?>) -> BubbleRow
    /// The icons, given the width they may take (nil until the bubble is measured).
    @ViewBuilder let controls: (_ rowWidth: CGFloat?) -> Controls
    @State private var bubbleWidth: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            bubbleRow($bubbleWidth)
            // Set in at both ends so the row sits under the bubble
            controls(bubbleWidth.map { width in max(0, width - ChatBubbleStyle.rowInset * 2) })
        }
    }
}

/// Smith beside his bubble: the orb, small, doing what he is doing (thinking, speaking,
/// listening). A tap talks to him, as the orb on the home screen does.
struct SmithBeside: View {
    var body: some View {
        TalkOrb(size: ChatBubbleStyle.orbSize)
            // The orb draws its glow beyond its size: held to its place beside the bubble
            .frame(width: ChatBubbleStyle.orbSize + 4, height: ChatBubbleStyle.orbSize + 4)
            .frame(width: ChatBubbleStyle.orbGutter, alignment: .leading)
            .padding(.bottom, 2)
    }
}

/// When a message appeared, beside its bubble at the bottom, to the second (so the time between
/// a message and the reply to it can be read off).
private struct BubbleTime: View {
    let sentAt: Date
    var body: some View {
        Text(sentAt, format: .dateTime.hour().minute().second())
            .font(Theme.rounded(11)).foregroundStyle(Theme.faint)
            .monospacedDigit().fixedSize()
            .padding(.bottom, 4)
            .accessibilityLabel(Text(sentAt, format: .dateTime.hour().minute().second()))
    }
}

/// An emoji reaction on a message: a small dark glass disc on the bubble's corner.
struct ReactionBadge: View {
    let emoji: String
    var body: some View {
        Text(emoji).font(.system(size: 17))
            .saturation(ChatBubbleStyle.emojiSaturation).opacity(ChatBubbleStyle.emojiOpacity)
            .frame(width: 32, height: 32)
            .background(Color.black.opacity(0.45), in: Circle())
            .background(.ultraThinMaterial.opacity(0.6), in: Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.12)))
            .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
            .accessibilityLabel("Reacted with \(emoji)")
    }
}

/// Where Smith's reply will be, while he is still thinking: three dots that rise and fall in
/// turn, what he is doing, and (once it has been a while) how long it has been.
struct ThinkingBubble: View {
    /// The tool he is using, in words; nil while he is simply thinking.
    let doing: String?
    @State private var began = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            TimelineView(.animation(minimumInterval: 1 / 20, paused: reduceMotion)) { timeline in
                let elapsed = timeline.date.timeIntervalSince(began)
                HStack(spacing: 8) {
                    ThinkingDots()
                    Text(label(seconds: Int(elapsed))).font(Theme.rounded(14)).foregroundStyle(Theme.dim)
                        .monospacedDigit().contentTransition(.numericText())
                }
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 18)
        .glassBubble(dark: true)
        .onAppear { began = Date() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(doing ?? "Thinking")
    }

    private func label(seconds: Int) -> String {
        let activity = doing ?? "Thinking"
        // The count appears only when the wait is long enough to wonder about
        return seconds >= 5 ? "\(activity) · \(seconds)s" : activity
    }
}
