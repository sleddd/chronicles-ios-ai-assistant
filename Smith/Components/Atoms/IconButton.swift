import SwiftUI

/// A round-cornered tap target holding one icon (search, add, back).
struct IconButton: View {
    let systemName: String
    let label: String
    var tint: Color = Theme.text
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.tap)
        .accessibilityLabel(label)
    }
}
