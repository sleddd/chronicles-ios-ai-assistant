import SwiftUI
import SmithCore

/// The conversation kept in view while they're on another screen: a glass chat bubble right
/// beside the orb (over the screen's title, or Home's greeting) with the companion's latest
/// reply, or that it is thinking. Tapping it opens the whole conversation where it was; × tucks
/// it away until the next reply. The conversation goes on either way.
struct ConversationPeek: View {
    @Environment(AppModel.self) private var app
    /// The widest the bubble gets.
    static let widest: CGFloat = 240
    /// The tallest the reply gets before it scrolls inside the bubble (about six lines).
    static let tallest: CGFloat = 132
    /// The room between the bubble and the orb it comes from.
    static let gapFromOrb: CGFloat = 8

    /// The reply's full height, so a short one makes a short bubble and a long one scrolls.
    @State private var replyHeight: CGFloat = 0

    var body: some View {
        let companion = CompanionName.resolved(app.store.settings.name)
        let reply = Self.latestReply(in: app.brain.lines)
        // The sharp corner points at the orb, to its right
        let bubble = UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18, bottomTrailingRadius: 18, topTrailingRadius: 5)
        Group {
            if let reply {
                HStack(alignment: .top, spacing: Theme.Space.tiny) {
                    ScrollView(.vertical) {
                        Text(Self.inlineMarkdown(reply.text))
                            .font(Theme.openSans(14)).foregroundStyle(Theme.text)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .onGeometryChange(for: CGFloat.self) { geometry in geometry.size.height.rounded(.up) } action: { height in
                                replyHeight = height
                            }
                    }
                    .frame(height: min(max(replyHeight, 1), Self.tallest))
                    .scrollBounceBehavior(.basedOnSize)
                    .contentShape(Rectangle())
                    // A tap opens the conversation; a drag scrolls the reply
                    .onTapGesture { app.showChat = true }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(companion): \(reply.text)")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens the conversation")
                    IconButton(systemName: "xmark", label: "Hide until the next reply", tint: Theme.dim, symbolSize: 11, tapSize: 26) {
                        app.peekHiddenReplyID = reply.id
                        app.peekHidden = true
                    }
                }
                .padding(.leading, Theme.Space.medium).padding(.trailing, Theme.Space.tiny).padding(.vertical, Theme.Space.small)
            } else {
                // Thinking: the dots, and nothing else
                ThinkingDots()
                    .padding(.horizontal, Theme.Space.medium).padding(.vertical, 14)
                    .contentShape(Rectangle())
                    .onTapGesture { app.showChat = true }
                    .accessibilityLabel("\(companion) is thinking")
            }
        }
        // Glass: what's behind (the greeting, the picture) shows through, blurred
        .background(bubble.fill(Color.white.opacity(0.06)))
        .background(bubble.fill(.ultraThinMaterial))
        .overlay(bubble.stroke(Color.white.opacity(0.22), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Shown while a conversation is going (and not open), unless tucked away until the next reply.
    static func isShown(app: AppModel) -> Bool {
        guard !app.showChat, !app.brain.lines.isEmpty else { return false }
        guard app.peekHidden else { return true }
        // A new reply (or a new message being answered) brings it back
        return latestReply(in: app.brain.lines)?.id != app.peekHiddenReplyID
    }

    /// The companion's reply to their latest message; nil while it hasn't started yet.
    static func latestReply(in lines: [ChatLine]) -> ChatLine? {
        let lastYours = lines.lastIndex { line in line.who == .you }
        guard let replyIndex = lines.lastIndex(where: { line in line.who == .smith }) else { return nil }
        if let lastYours, replyIndex < lastYours { return nil }
        return lines[replyIndex].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : lines[replyIndex]
    }

    /// Bold, italics and links as in the chat; anything else shown as written.
    static func inlineMarkdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

extension View {
    /// The reply bubble, to the left of this orb, when there is one to show: it floats over what is
    /// beside the orb (a title, the greeting) and moves nothing.
    func conversationPeekBeside(orbSize: CGFloat) -> some View {
        modifier(ConversationPeekBesideOrb(orbSize: orbSize))
    }
}

private struct ConversationPeekBesideOrb: ViewModifier {
    @Environment(AppModel.self) private var app
    let orbSize: CGFloat

    func body(content: Content) -> some View {
        let shown = ConversationPeek.isShown(app: app)
        content.overlay(alignment: .trailing) {
            ZStack(alignment: .trailing) {
                if shown {
                    ConversationPeek()
                        .transition(.scale(scale: 0.85, anchor: .trailing).combined(with: .opacity))
                }
            }
            // Laid out at the widest it may be, ending just left of the orb
            .frame(width: ConversationPeek.widest, alignment: .trailing)
            .offset(x: -(orbSize + ConversationPeek.gapFromOrb))
            .animation(.easeOut(duration: 0.22), value: shown)
        }
    }
}
