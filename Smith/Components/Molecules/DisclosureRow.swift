import SwiftUI

/// A line that opens to show more underneath: a title, a grey line under it, and a chevron.
struct DisclosureRow<Content: View>: View {
    let title: String
    let detail: String
    @Binding var isOpen: Bool
    @ViewBuilder var content: Content
    @Environment(\.isCompactWidget) private var isCompact

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeInOut(duration: 0.25)) { isOpen.toggle() } } label: {
                HStack(spacing: Theme.Space.medium) {
                    VStack(alignment: .leading, spacing: 5) {
                        SmithText(title, isCompact ? .widgetItemCompact : .widgetItem).fixedSize(horizontal: false, vertical: true)
                        if !isCompact { SmithText(detail, .widgetDetail).lineSpacing(3) }
                    }
                    Spacer(minLength: Theme.Space.small)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.system(size: 17, weight: .regular)).foregroundStyle(Theme.planAccent)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.tap)
            if isOpen {
                DividedRows { content }.padding(.top, 8)
            }
        }
    }
}
