import SwiftUI

/// A round-cornered tap target holding one icon (search, add, back).
struct IconButton: View {
    let systemName: String
    let label: String
    var tint: Color = Theme.text
    /// The symbol's size, and the square the tap lands in.
    var symbolSize: CGFloat = 20
    var tapSize: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: symbolSize, weight: .light))
                .foregroundStyle(tint)
                .frame(width: tapSize, height: tapSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.tap)
        .accessibilityLabel(label)
    }
}
