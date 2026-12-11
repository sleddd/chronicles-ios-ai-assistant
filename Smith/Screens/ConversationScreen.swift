import SwiftUI
import SmithCore

/// The conversation with the companion: the chat, and the typing box with its mic.
/// Opened by the first message sent from Home; Done closes it.
struct ConversationScreen: View {
    @Environment(AppModel.self) private var app
    private let sidePadding: CGFloat = 20

    var body: some View {
        @Bindable var model = app
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                HStack(spacing: Theme.Space.small) {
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
}
