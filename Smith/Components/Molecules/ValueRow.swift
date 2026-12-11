import SwiftUI

/// A line of a widget: an icon (optional), what it is, its value underneath in grey, and
/// something at the end.
struct ValueRow<Icon: View, Trailing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var icon: Icon
    @ViewBuilder var trailing: Trailing
    @Environment(\.isCompactWidget) private var isCompact

    var body: some View {
        // The icon and what's at the end sit on the title's line, at the top of the row
        HStack(alignment: .top, spacing: isCompact ? 6 : Theme.Space.medium) {
            if Icon.self != EmptyView.self {
                icon.scaleEffect(isCompact ? 0.82 : 1).frame(width: isCompact ? 22 : Self.iconColumn, height: titleLine)
                    .padding(.trailing, isCompact ? 2 : Self.iconToText - Theme.Space.medium)
            }
            VStack(alignment: .leading, spacing: isCompact ? 2 : 4) {
                SmithText(title, isCompact ? .widgetItemCompact : .widgetItem).lineSpacing(isCompact ? 2 : 4).fixedSize(horizontal: false, vertical: true)
                SmithText(detail, isCompact ? .widgetDetailCompact : .widgetDetail).lineSpacing(isCompact ? 1 : 3).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing.frame(height: titleLine)
        }
    }

    /// The height of the title's first line (Open Sans sets lines 1.36 times its size apart).
    private var titleLine: CGFloat { Theme.scaled(isCompact ? 15 : 18) * 1.36 }

    /// The icons sit in a column this wide, the words this far from its left.
    static var iconColumn: CGFloat { 28 }
    static var iconToText: CGFloat { 18 }
}

extension ValueRow where Icon == EmptyView {
    init(title: String, detail: String, @ViewBuilder trailing: () -> Trailing) {
        self.init(title: title, detail: detail, icon: { EmptyView() }, trailing: trailing)
    }
}
