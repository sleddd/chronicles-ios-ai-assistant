import SwiftUI

/// A card of settings, in the Home widgets' style: the same faint panel lit from above, a thin
/// Work Sans title over a divider, then its fields. Switches and pickers inside take the accent;
/// words are Open Sans.
struct GlassCard<Content: View>: View {
    /// A heading inside the card, with a divider under it, before what the card holds.
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        WidgetPanel {
            VStack(alignment: .leading, spacing: 0) {
                if let title {
                    SmithText(title, .widgetTitle).accessibilityAddTraits(.isHeader)
                        .padding(.bottom, WidgetHeaderMetrics.titleToDivider)
                    Rectangle().fill(Theme.planDivider).frame(height: 1)
                        .padding(.bottom, WidgetHeaderMetrics.dividerToContent + 14)
                }
                // Each setting apart from the next by a line; the words explaining one (a Caption) stay with it
                Group(subviews: content) { parts in
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                            if part.containerValues.isSettingNote {
                                part.padding(.top, 8)
                            } else {
                                if index > 0 { Rectangle().fill(Theme.planDivider.opacity(0.7)).frame(height: 1).padding(.vertical, 16) }
                                part
                            }
                        }
                    }
                }
                    .font(Theme.openSans(17))
                    .foregroundStyle(Theme.planText)
                    .toggleStyle(.trailingSwitch)
                    .tint(Theme.planAccent)
            }
        }
        // Titled cards follow one another down a page: room between them
        .padding(.top, title == nil ? 0 : 14)
    }
}
