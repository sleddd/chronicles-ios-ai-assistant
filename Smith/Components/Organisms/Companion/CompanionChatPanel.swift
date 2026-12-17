import SwiftUI
import SmithCore

/// The chat with the companion, hanging under its name tag over the page: a header (its small orb,
/// its name, how it replies, and × to close), the conversation, a few quick asks, and the box to
/// type in. Closing it leaves the conversation going; the name tag opens it again.
struct CompanionChatPanel: View {
    @Environment(AppModel.self) private var app

    static let preferredWidth: CGFloat = 380
    static let cornerRadius: CGFloat = 22
    private static let orbSize: CGFloat = 30

    private var companionName: String { CompanionName.resolved(app.store.settings.name) }

    var body: some View {
        @Bindable var model = app
        VStack(spacing: 0) {
            header
            Hairline()
            if app.brain.lines.isEmpty && !app.brain.isThinking {
                Spacer(minLength: 0)
            } else {
                ChatView(sidePadding: isFullScreen ? 20 : 14, compact: true)
            }
            if let notice = app.safety.notice {
                SmithText(notice, .detail, color: Theme.amber).multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.top, 6)
            }
            quickAsks
            InputBar(text: $model.draft, prompt: "Message \(companionName)",
                     sidePadding: 12, showsMic: true, accent: Theme.violet, compact: true) { app.sendDraft() }
                .padding(.bottom, 12)
        }
        // Full screen: the whole window, its reading column in the middle; otherwise a card
        .frame(maxWidth: isFullScreen ? HomeView.contentWidth : .infinity)
        .frame(maxWidth: .infinity)
        .background { if !isFullScreen { card } }
        .overlay { if !isFullScreen { cardShape.stroke(Color.white.opacity(0.1)) } }
        .shadow(color: .black.opacity(isFullScreen ? 0 : 0.45), radius: 24, y: 12)
    }

    private var isFullScreen: Bool { app.chatFullScreen }
    private var cardShape: RoundedRectangle { RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous) }
    private var card: some View {
        cardShape.fill(Color(red: 0.07, green: 0.07, blue: 0.11).opacity(0.94))
            .background(.ultraThinMaterial, in: cardShape)
    }

    private var header: some View {
        HStack(spacing: 10) {
            TalkOrb(size: Self.orbSize).frame(width: Self.orbSize, height: Self.orbSize)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: companionName).font(Theme.openSans(15, .bold)).foregroundStyle(Theme.text)
                Text(app.store.settings.muted ? "Replies in text" : "Replies by voice and text")
                    .font(Theme.openSans(12)).foregroundStyle(Theme.dim)
            }
            Spacer(minLength: 8)
            Button { app.chatFullScreen.toggle() } label: {
                Image(systemName: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.soft)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.tap)
            .accessibilityLabel(isFullScreen ? "Make the chat smaller" : "Make the chat full screen")
            .help(isFullScreen ? "Smaller" : "Full screen")
            Menu {
                Button("Start over") { app.startOver() }
                Button("End the conversation") { app.endConversation() }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.soft)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("More")
            Button { app.leaveConversationOpen() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.soft)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.tap).accessibilityLabel("Close the chat")
        }
        .padding(.horizontal, 14).padding(.vertical, 12).padding(.top, isFullScreen ? Theme.Space.medium : 0)
    }

    /// Quick asks: two sent as they are, and one that starts the message for them to finish.
    private var quickAsks: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Today's plan") { app.typed("What's my plan for today?") }
                chip("Weather") { app.typed("What's the weather like today?") }
                chip("Remind me") { app.draft = "Remind me to " }
            }
            .padding(.horizontal, 14)
        }
        .padding(.vertical, 10)
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Theme.openSans(12, .semibold)).foregroundStyle(Theme.soft)
                .padding(.horizontal, 12).frame(height: 28)
                .overlay(Capsule().stroke(Color.white.opacity(0.18)))
                .contentShape(Capsule())
        }
        .buttonStyle(.tap)
    }
}
