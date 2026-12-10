import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SmithCore

/// Copies a letter or a chat bubble; says "Copied" for a moment.
struct CopyButton: View {
    let text: String
    var compact = false
    var what = "Copy the letter"
    @State private var copied = false
    var body: some View {
        Button {
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            #else
            UIPasteboard.general.string = text
            #endif
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        } label: {
            let icon = copied ? "checkmark" : "doc.on.doc"
            if compact { Image(systemName: icon) } else { Label(copied ? "Copied" : "Copy", systemImage: icon) }
        }
        .buttonStyle(.tap).help(what).accessibilityLabel(copied ? "Copied" : what)
    }
}
