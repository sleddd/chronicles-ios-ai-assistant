import SwiftUI
import SmithCore

/// Copies a letter or a chat bubble; says "Copied" for a moment.
struct CopyButton: View {
    let text: String
    var compact = false
    var what = "Copy the letter"
    @State private var copied = false
    /// How long the button says "Copied".
    private static let copiedNoticeSeconds = 1.5
    var body: some View {
        Button {
            Clipboard.copy(text)
            copied = true
            Task { try? await Task.sleep(for: .seconds(Self.copiedNoticeSeconds)); copied = false }
        } label: {
            let icon = copied ? "checkmark" : "doc.on.doc"
            if compact { Image(systemName: icon) } else { Label(copied ? "Copied" : "Copy", systemImage: icon) }
        }
        .buttonStyle(.tap).help(what).accessibilityLabel(copied ? "Copied" : what)
    }
}
