import SwiftUI

/// A square-ish tile with an icon over a label: one choice in a grid.
struct ActionTile: View {
    let icon: String
    let title: String
    var detail: String?
    var minimumHeight: CGFloat = 96
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: Theme.Space.small) {
                AccentIcon(systemName: icon, size: 26)
                SmithText(title, .body).multilineTextAlignment(.center)
                if let detail { SmithText(detail, .caption).multilineTextAlignment(.center) }
            }
            .frame(maxWidth: .infinity, minHeight: minimumHeight)
            .padding(Theme.Space.medium)
            .surface(radius: Theme.Radius.tile)
            .contentShape(Rectangle())
        }
        .buttonStyle(.tap)
    }
}
