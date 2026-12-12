import SwiftUI
import SmithCore

/// The message box that sits just above the tab bar on every screen, so the companion is always
/// in reach: type to them, or tap the waveform to talk. Only when there is an AI to talk to.
/// While a conversation is going, its latest reply shows in a bubble over the top of the screen
/// (`ConversationPeek`), so they can talk while working on the screen they're on.
struct CompanionMessageBar: View {
    @Environment(AppModel.self) private var app
    @State private var pageWidth: CGFloat = 0

    var body: some View {
        @Bindable var model = app
        let companion = CompanionName.resolved(app.store.settings.name)
        VStack(spacing: Theme.Space.small) {
            if app.voice.state == .listening {
                HStack(spacing: 8) { StatusDot(isOn: true); SmithText("Listening", .detail, color: Theme.text) }
            }
            MessageBar(prompt: "Message \(companion) or capture…", text: $model.draft, onVoice: { app.orbTapped() }, onSend: { app.sendDraft() })
        }
        .padding(.horizontal, Theme.pageMargin(forWidth: pageWidth)).padding(.vertical, Theme.Space.medium)
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { newWidth in
            if abs(newWidth - pageWidth) >= 1 { pageWidth = newWidth }
        }
    }
}
