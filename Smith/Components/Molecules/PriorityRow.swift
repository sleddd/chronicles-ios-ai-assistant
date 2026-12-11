import SwiftUI

/// A priority to tick: a small round box and its words (struck through once done).
struct PriorityRow: View {
    let title: String
    let isDone: Bool
    var isEnabled = true
    let toggle: () -> Void
    /// Takes it off the list (none: it can't be removed here).
    var onRemove: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            Button(action: toggle) {
                TickCircle(isDone: isDone)
                .frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.tap)
            .disabled(!isEnabled)
            .accessibilityLabel(isDone ? "Done" : "Not done")
            SmithText(title, .focusTitle, color: isDone ? Theme.planSecondary : Theme.planText)
                .strikethrough(isDone, color: Theme.planSecondary)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .removable("Remove \(title)", enabled: isEnabled, remove: onRemove)
    }
}
