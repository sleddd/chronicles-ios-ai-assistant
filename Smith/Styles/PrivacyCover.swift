import SwiftUI
import SmithCore

private struct PrivacyCover: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content.overlay { if !SceneActivity.shared.isVisible { Theme.ink.ignoresSafeArea() } }
        #else
        content
        #endif
    }
}

extension View {
    /// Covers a sheet while Smith is not in front. Sheets sit above the cover on the main
    /// window, so each one carries its own.
    func privacyCover() -> some View { modifier(PrivacyCover()) }
}
