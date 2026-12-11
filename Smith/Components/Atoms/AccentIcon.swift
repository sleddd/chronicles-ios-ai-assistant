import SwiftUI

/// A line icon in the accent teal: the leading mark of a row or tile.
struct AccentIcon: View {
    let systemName: String
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size, weight: .light))
            .foregroundStyle(Theme.accent)
            .accessibilityHidden(true)
    }
}
