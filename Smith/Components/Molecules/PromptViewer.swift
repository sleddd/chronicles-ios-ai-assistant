import SwiftUI

/// The exact text sent to the AI, built by the same code that sends it, so it can be
/// read in full. Shown only here, on this device; nothing is copied or saved.
struct PromptViewer: View {
    let title: String
    let text: () -> String
    @State private var shown: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { shown = shown == nil ? text() : nil } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(shown == nil ? 0 : 90))
                    Text(title)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.tap).foregroundStyle(Theme.planAccent)
            .accessibilityValue(shown == nil ? "Closed" : "Open")
            if let shown {
                ScrollView {
                    Text(shown)
                        .font(Theme.mono(11)).foregroundStyle(Theme.dim).lineSpacing(3)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .frame(maxHeight: 420)
                .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }
}
