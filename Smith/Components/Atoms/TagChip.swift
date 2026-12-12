import SwiftUI

/// A word or short phrase in a quiet capsule, to read rather than tap: an interest, a taste.
/// (FilterPill is the one to tap; FlowChips the one with a remove button.) With `remove`, it gets
/// a small × of its own, for saying "not this" to something offered.
struct TagChip: View {
    let title: String
    var isHighlighted = false
    /// When given, a small × at the end takes the chip away ("not this").
    var remove: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: Theme.Space.tiny + 2) {
            Text(verbatim: title)
            if let remove {
                Button(action: remove) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.tap)
                .accessibilityLabel("Not \(title)")
            }
        }
            .font(Theme.openSans(14))
            .foregroundStyle(isHighlighted ? Theme.accent : Theme.planText)
            .padding(.leading, Theme.Space.medium).padding(.trailing, remove == nil ? Theme.Space.medium : Theme.Space.small)
            .frame(minHeight: 30)
            .background(isHighlighted ? Theme.accentWash : Theme.surface, in: Capsule())
            .overlay(Capsule().stroke(isHighlighted ? Theme.accent.opacity(0.4) : Theme.hairline))
    }
}
