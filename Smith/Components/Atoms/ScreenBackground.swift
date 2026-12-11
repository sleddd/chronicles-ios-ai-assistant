import SwiftUI

/// The page behind every screen, as in the designs: a plain, very dark navy-black.
struct ScreenBackground: View {
    var body: some View {
        Theme.canvasDeep.ignoresSafeArea().accessibilityHidden(true)
    }
}
