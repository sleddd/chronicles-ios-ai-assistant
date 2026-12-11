import SwiftUI
import SmithCore

/// What every sheet, popover and full-screen cover in Smith carries: the privacy cover for the
/// app switcher (a sheet sits above the main window's own cover), and closing when Smith locks,
/// so nothing stays open over the lock screen.
private struct SmithSheet: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .privacyCover()
            .onChange(of: app.chronicles.isLocked) { _, isLocked in if isLocked { dismiss() } }
    }
}

extension View {
    /// For the root of a sheet, popover or full-screen cover: covered in the app switcher and
    /// closed on lock. Needs the AppModel in the environment.
    func smithSheet() -> some View { modifier(SmithSheet()) }
}
