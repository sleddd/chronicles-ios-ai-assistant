import SwiftUI

/// A small outlined number at the end of a row ("6", "24").
struct CountBadge: View {
    let count: Int

    var body: some View {
        Text(verbatim: "\(count)")
            .font(Theme.openSans(13, .medium)).foregroundStyle(Theme.soft)
            .padding(.horizontal, 9).frame(minWidth: 28, minHeight: 24)
            .background(Theme.surfaceRaised, in: Capsule())
    }
}
