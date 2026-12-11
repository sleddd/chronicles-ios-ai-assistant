import SwiftUI

/// Widgets side by side in one row, each given its share of the width and all as tall as the
/// tallest. Each is measured once at its width and then placed at that height, so a widget
/// opening or closing just resizes the row (with no back and forth between measuring and filling).
struct EqualHeightRow: Layout {
    /// Each slot's share of the width, left to right (a row may have fewer widgets than slots:
    /// the rest stay empty, so the widths line up with full rows).
    var shares: [CGFloat]
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        let widths = slotWidths(width)
        let height = zip(subviews, widths).map { subview, slotWidth in
            subview.sizeThatFits(ProposedViewSize(width: slotWidth, height: nil)).height
        }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = slotWidths(bounds.width)
        var x = bounds.minX
        for (subview, slotWidth) in zip(subviews, widths) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: slotWidth, height: bounds.height))
            x += slotWidth + spacing
        }
    }

    private func slotWidths(_ width: CGFloat) -> [CGFloat] {
        let usable = max(0, width - spacing * CGFloat(max(0, shares.count - 1)))
        let total = shares.reduce(0, +)
        return shares.map { usable * $0 / max(total, 0.0001) }
    }
}
