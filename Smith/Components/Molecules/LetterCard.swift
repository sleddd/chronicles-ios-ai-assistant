import SwiftUI
import SmithCore

/// One letter in the inbox: its date, the heart, hear, copy and delete buttons, and its words.
struct LetterCard: View {
    let letter: Letter
    var isHearing = false
    let onFavorite: () -> Void
    let onHear: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            HStack(spacing: Theme.Space.small) {
                SmithText(letter.date.formatted(.dateTime.month(.abbreviated).day().year().hour().minute()), .detail)
                Spacer(minLength: 0)
                cardButton(letter.isFavorite ? "heart.fill" : "heart", label: letter.isFavorite ? "Remove from favorites" : "Favorite",
                           tint: letter.isFavorite ? Theme.magenta : Theme.soft, action: onFavorite)
                cardButton(isHearing ? "stop.fill" : "speaker.wave.2", label: isHearing ? "Stop" : "Hear this letter", tint: Theme.soft, action: onHear)
                cardButton("doc.on.doc", label: "Copy", tint: Theme.soft, action: onCopy)
                cardButton("trash", label: "Delete", tint: Theme.soft, action: onDelete)
            }
            Text(verbatim: letter.text)
                .font(Theme.serif(16).italic()).foregroundStyle(Theme.text).lineSpacing(6)
                .lineLimit(isOpen ? nil : 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            Button { withAnimation(.easeInOut(duration: 0.2)) { isOpen.toggle() } } label: {
                Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.tap).accessibilityLabel(isOpen ? "Show less" : "Read all")
        }
        .padding(Theme.Space.large)
        .surface()
    }

    private func cardButton(_ systemName: String, label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName).font(.system(size: 17, weight: .light)).foregroundStyle(tint).frame(width: 34, height: 34).contentShape(Rectangle())
        }
        .buttonStyle(.tap).accessibilityLabel(label)
    }
}
