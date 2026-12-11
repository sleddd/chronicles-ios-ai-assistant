import SwiftUI
import SmithCore

/// Before Smith's AI is used: 18 or older, and what Smith does when someone is struggling.
struct ConsentView: View {
    @Environment(AppModel.self) private var app
    @State private var working = false

    var body: some View {
        ZStack {
            NightBackground()
            VStack(alignment: .leading, spacing: 16) {
                Caption("Before we start", size: 12, color: Theme.text)
                Text("Smith is for adults").font(Theme.rounded(26)).foregroundStyle(Theme.text)
                VStack(alignment: .leading, spacing: 10) {
                    bullet("Smith is an AI, not a person, a therapist or a crisis service. It can’t call anyone for you.")
                    bullet("If you mention suicide, self-harm or an eating disorder, Smith shows free helplines and won’t give harmful details. In an emergency, call 911; for support any time, call or text 988.")
                    bullet("Requests the AI declines are counted, with nothing of what you said kept. Many in a short time pause Smith’s AI for a day, and repeated pauses turn it off. This follows Anthropic’s usage policies.")
                    bullet("With Chronicles connected, this confirmation and the count are shared with Chronicles’ In-App AI.")
                }
                if let consentError = app.safety.consentError { Text(consentError).font(Theme.rounded(12)).foregroundStyle(Theme.rose) }
                Button {
                    working = true
                    Task { await app.safety.confirmAdult(); working = false }
                } label: {
                    HStack { if working { ProgressView().controlSize(.small) }; Text("I’m 18 or older") }
                        .font(Theme.rounded(16, .medium)).foregroundStyle(Theme.glowButtonText).padding(.horizontal, 28).padding(.vertical, 11)
                        .background(LinearGradient(colors: [Theme.glowCyanLight, Theme.glowCyan], startPoint: .top, endPoint: .bottom), in: Capsule())
                }
                .buttonStyle(.tap).disabled(working).padding(.top, 6)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(32)
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(Theme.text)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle().fill(Theme.planAccent).frame(width: 5, height: 5)
            Text(text).font(Theme.rounded(14)).foregroundStyle(Theme.soft).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
    }
}
