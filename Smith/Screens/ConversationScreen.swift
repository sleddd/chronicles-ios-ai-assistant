import SwiftUI
import SmithCore

/// The conversation with the companion: the chat, and the typing box with its mic.
/// Opened from the reply shown above the message bar; the back button returns to the screen they
/// were on with the conversation still going, and Done ends it.
struct ConversationScreen: View {
    @Environment(AppModel.self) private var app
    private let sidePadding: CGFloat = 20

    var body: some View {
        @Bindable var model = app
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                HStack(spacing: Theme.Space.small) {
                    QuietButton(title: backTitle, systemImage: "chevron.left") { app.leaveConversationOpen() }
                        .accessibilityHint("The conversation stays open")
                    SmithText(CompanionName.resolved(app.store.settings.name), .sectionTitle)
                    Spacer()
                    MuteButton()
                    IconButton(systemName: "arrow.clockwise", label: "Start over", tint: Theme.soft) { app.startOver() }
                    IconButton(systemName: "xmark", label: "Done", tint: Theme.soft) { app.endConversation() }
                }
                .padding(.horizontal, Theme.Space.extraLarge).padding(.top, Theme.Space.medium)
                Hairline().padding(.horizontal, Theme.Space.extraLarge)
                ChatView(sidePadding: sidePadding + 14)
                Hairline().padding(.horizontal, Theme.Space.extraLarge)
                if let notice = app.safety.notice {
                    SmithText(notice, .detail, color: Theme.amber).multilineTextAlignment(.center).padding(.top, Theme.Space.small)
                }
                InputBar(text: $model.draft, prompt: "Message \(CompanionName.resolved(app.store.settings.name))…",
                         sidePadding: sidePadding, showsMic: true) { app.sendDraft() }
                    .padding(.top, Theme.Space.medium)
                Color.clear.frame(height: Theme.Space.large)
            }
            // The whole width of the window (iPad and Mac alike): the chat and the typing box keep
            // to their own wide reading column (HomeView.contentWidth) inside it
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Theme.text)
    }

    /// "Home", "Journal": the screen the back button returns to.
    private var backTitle: String { app.tab.title }
}
