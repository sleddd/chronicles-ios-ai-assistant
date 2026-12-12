import SwiftUI

/// A secondary action in plain words, with no pill around it: "Skip for now", "Back".
/// Takes a comfortable height so it is easy to hit beside a PrimaryButton.
struct QuietButton: View {
    let title: String
    var systemImage: String?
    /// Stretches across the space it's given (as under a PrimaryButton); otherwise as wide as its words.
    var fillsWidth = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.tiny) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 13, weight: .medium)) }
                Text(verbatim: title).font(Theme.openSans(15, .medium))
            }
            .foregroundStyle(Theme.soft)
            .frame(maxWidth: fillsWidth ? .infinity : nil).frame(height: 44)
            .padding(.horizontal, fillsWidth ? 0 : Theme.Space.small)
            .contentShape(Rectangle())
        }
        .buttonStyle(.tap)
    }
}
