import SwiftUI

/// The head of a Home widget, as in Today's Plan: a lavender line icon, the large thin title,
/// anything at the end (a count, a chevron), and a divider under it.
struct WidgetHeader<Icon: View, Trailing: View>: View {
    let title: String
    @ViewBuilder var icon: Icon
    @ViewBuilder var trailing: Trailing
    @Environment(\.isCompactWidget) private var isCompact

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // No spacing of the row's own: the gaps are set one by one, so the spacer adds none
            HStack(spacing: 0) {
                if isCompact {
                    icon.scaleEffect(0.75).frame(width: 24, height: 22).offset(y: WidgetHeaderMetrics.iconDrop)
                } else {
                    icon.offset(y: WidgetHeaderMetrics.iconDrop)
                }
                // The title keeps its line; the note beside it gives way first
                SmithText(title, isCompact ? .widgetTitleCompact : .widgetTitle).lineLimit(isCompact ? 2 : 1).minimumScaleFactor(0.8)
                    .layoutPriority(1).accessibilityAddTraits(.isHeader)
                    .padding(.leading, isCompact ? 8 : WidgetHeaderMetrics.iconToTitle)
                Spacer(minLength: isCompact ? 4 : Theme.Space.small)
                trailing
            }
            .padding(.bottom, isCompact ? 12 : WidgetHeaderMetrics.titleToDivider)
            Rectangle().fill(Theme.planDivider).frame(height: 1)
        }
        // A little room between the title's line and what's under it
        .padding(.bottom, WidgetHeaderMetrics.dividerToContent)
    }
}

/// A widget header's spacing, in points, measured from the Today's Plan design.
enum WidgetHeaderMetrics {
    static let iconDrop: CGFloat = 3
    static let iconToTitle: CGFloat = 24
    static let titleToDivider: CGFloat = 17
    /// Below the divider, before the widget's own content starts.
    static let dividerToContent: CGFloat = 6
}

extension WidgetHeader where Trailing == EmptyView {
    init(title: String, @ViewBuilder icon: () -> Icon) {
        self.init(title: title, icon: icon) { EmptyView() }
    }
}

/// The end of a widget header: a count in grey and a chevron, tappable as one.
struct WidgetHeaderNote: View {
    let text: String
    /// "chevron.up", "chevron.down" or "chevron.right".
    let chevron: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if !text.isEmpty { SmithText(text, .widgetNote).lineLimit(1).fixedSize() }
                Image(systemName: chevron).font(.system(size: 16, weight: .regular)).foregroundStyle(Theme.planText)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.tap)
    }
}
