import SwiftUI

/// Chronicles' outlined field box (formKit's BoxInput): no fill, a fine edge that turns the accent
/// while you type in it, rounded 10, 48 tall, its words 16 in from the sides.
struct EntryBoxModifier: ViewModifier {
    var isFocused: Bool
    var minHeight: CGFloat = EntryStyle.boxHeight
    var verticalPadding: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .font(EntryStyle.body)
            .foregroundStyle(EntryStyle.textSecondary)
            .padding(.horizontal, 16).padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: EntryStyle.boxRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: EntryStyle.boxRadius, style: .continuous)
                    .strokeBorder(isFocused ? EntryStyle.accent : EntryStyle.borderCard, lineWidth: 1)
            )
            .animation(.easeOut(duration: 0.12), value: isFocused)
    }
}

extension View {
    func entryBox(isFocused: Bool, minHeight: CGFloat = EntryStyle.boxHeight, verticalPadding: CGFloat = 0) -> some View {
        modifier(EntryBoxModifier(isFocused: isFocused, minHeight: minHeight, verticalPadding: verticalPadding))
    }
}

/// A placeholder in Chronicles' hint grey.
func entryPrompt(_ words: String) -> Text { Text(verbatim: words).foregroundStyle(EntryStyle.textHint) }
