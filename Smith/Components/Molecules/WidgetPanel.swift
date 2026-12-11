import SwiftUI

/// The card behind a Home widget, as in the designs: barely there. No fill of its own, only a
/// faint reflection of light from above (lighter at the top, fading to nothing toward the
/// bottom, with just a trace of it caught again at the very bottom), a hairline edge that does
/// the same, and a soft shadow under it.
struct WidgetPanel<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.isCompactWidget) private var isCompact

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: WidgetPanelMetrics.cornerRadius, style: .continuous) }

    var body: some View {
        content
            .padding(.horizontal, isCompact ? WidgetPanelMetrics.compactInset : WidgetPanelMetrics.sideInset)
            .padding(.top, isCompact ? WidgetPanelMetrics.compactInset : WidgetPanelMetrics.topInset)
            .padding(.bottom, isCompact ? WidgetPanelMetrics.compactInset : WidgetPanelMetrics.bottomInset)
            // As tall as it's given (beside another, the taller one), its content at the top
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                shape
                    .fill(LinearGradient(stops: [
                        .init(color: .white.opacity(0.04), location: 0), .init(color: .white.opacity(0.018), location: 0.45),
                        .init(color: .white.opacity(0.006), location: 0.78), .init(color: .white.opacity(0.026), location: 1),
                    ], startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
            }
            .overlay(shape.strokeBorder(LinearGradient(stops: [
                .init(color: .white.opacity(0.09), location: 0), .init(color: .white.opacity(0.03), location: 0.4),
                .init(color: .white.opacity(0.015), location: 0.7), .init(color: .white.opacity(0.055), location: 1),
            ], startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }
}

/// A widget panel's room inside and its corners, in points.
enum WidgetPanelMetrics {
    static let sideInset: CGFloat = 22
    static let topInset: CGFloat = 26
    static let bottomInset: CGFloat = 22
    static let cornerRadius: CGFloat = 22
    /// All round, for a compact widget (two side by side on a phone).
    static let compactInset: CGFloat = 14
}
