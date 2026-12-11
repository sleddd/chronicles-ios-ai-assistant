import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Puts text on the system clipboard for a short while: it stays on this device (no Universal
/// Clipboard) and is taken off again, so a letter or a reply doesn't linger there.
enum Clipboard {
    /// How long copied text stays on the clipboard.
    static let lifetime: TimeInterval = 2 * 60

    static func copy(_ text: String) {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        // Cleared later only if nothing else was copied since
        let changeCountAfterCopy = pasteboard.changeCount
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(lifetime))
            if NSPasteboard.general.changeCount == changeCountAfterCopy { NSPasteboard.general.clearContents() }
        }
        #else
        UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: text]],
                                      options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(lifetime)])
        #endif
    }
}
