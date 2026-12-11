import SwiftUI

/// The "Message Sam…" bar: a voice mark, a field and a send arrow.
struct MessageBar: View {
    let prompt: String
    @Binding var text: String
    var onVoice: () -> Void
    var onSend: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.medium) {
            Button(action: onVoice) {
                Image(systemName: "waveform").font(.system(size: 20, weight: .light)).foregroundStyle(Theme.text)
                    .frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.tap).accessibilityLabel("Talk")
            TextField("", text: $text, prompt: Text(verbatim: prompt).foregroundStyle(Theme.dim))
                .textFieldStyle(.plain).font(Theme.openSans(16)).foregroundStyle(Theme.text)
                .focusEffectDisabled().onSubmit(onSend)
                .accessibilityLabel(prompt)
            Button(action: onSend) {
                Image(systemName: "paperplane").font(.system(size: 20, weight: .regular)).foregroundStyle(Theme.accent)
                    .frame(width: 42, height: 42).contentShape(Circle())
            }
            .buttonStyle(.tap).accessibilityLabel("Send")
        }
        .padding(.horizontal, Theme.Space.large).frame(height: 60)
        .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 1))
    }
}
