import SwiftUI

/// The top of a screen: a back arrow when it was opened from another, and the title in large
/// thin type. (Adding is the + in the bar along the bottom.)
struct ScreenTitleBar: View {
    static let orbSize: CGFloat = 46
    let title: String
    var showsBack = false
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: Theme.Space.small) {
            if showsBack {
                IconButton(systemName: "chevron.left", label: "Back") { dismiss() }
            }
            SmithText(title, .screenTitle).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            Spacer(minLength: Theme.Space.small)
            // As on Home: the orb at the right, tap to talk
            if app.hasAI {
                TalkOrb(size: Self.orbSize).frame(width: Self.orbSize, height: Self.orbSize)
                    .conversationPeekBeside(orbSize: Self.orbSize)
                MuteButton().padding(.leading, MuteButton.gapFromOrb)
            }
        }
    }
}
