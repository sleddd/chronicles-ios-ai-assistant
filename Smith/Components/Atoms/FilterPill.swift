import SwiftUI

/// A small rounded choice, such as "All 52" or "Favorites 17".
struct FilterPill: View {
    let title: String
    var systemImage: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.small) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 13)) }
                Text(verbatim: title).font(Theme.openSans(14, .medium))
            }
            .foregroundStyle(isSelected ? Theme.accent : Theme.soft)
            .padding(.horizontal, Theme.Space.large).frame(height: 38)
            .background(isSelected ? Theme.accentWash : Theme.surface, in: Capsule())
            .overlay(Capsule().stroke(isSelected ? Theme.accent.opacity(0.5) : Theme.hairline))
        }
        .buttonStyle(.tap)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
