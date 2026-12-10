import SwiftUI
import SmithCore

struct GlassCard<Content: View>: View {
    /// A heading inside the card, with a hairline under it, before what the card holds.
    var title: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let title {
                Text(title).font(Theme.rounded(16, .semibold)).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                Rectangle().fill(.white.opacity(0.1)).frame(height: 1).padding(.bottom, 4)
            }
            content
        }
        .padding(.horizontal, 26).padding(.vertical, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .smithCard(radius: 20)
        // Titled cards follow one another down a page: room between them
        .padding(.top, title == nil ? 0 : 14)
    }
}
