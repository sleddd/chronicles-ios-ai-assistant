import SwiftUI
import SmithCore

/// The letter rules on a page of their own, opened from the Letters page.
struct LetterRulesPage: View {
    var onClose: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text("Letter rules").font(Theme.rounded(16, .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.soft)
                        .frame(width: 44, height: 44).overlay(Circle().stroke(.white.opacity(0.13)))
                }
                .buttonStyle(.tap).help("Back to letters").accessibilityLabel("Back to letters")
            }
            ScrollView {
                LetterRulesEditor()
                    .lineSpacing(Theme.readingSpacing)
                    .padding(.horizontal, 30).padding(.vertical, 26)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .smithCard()
            }
            .scrollIndicators(.hidden)
        }
    }
}
