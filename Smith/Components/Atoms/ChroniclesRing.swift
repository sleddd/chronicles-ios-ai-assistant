import SwiftUI

/// Chronicles' mark: an open ring (a circle with a slightly off-centre hollow), in its
/// teal gradient. The same shape as the Chronicles app icon, drawn here so it stays sharp.
struct ChroniclesRingShape: Shape {
    func path(in rect: CGRect) -> Path {
        // The icon is drawn on a 100 × 100 grid: an outer circle of radius 44 at the centre,
        // and an inner one of radius 39 pushed up and to the right
        let scale = min(rect.width, rect.height) / 100
        let originX = rect.midX - 50 * scale, originY = rect.midY - 50 * scale
        func circle(centerX: CGFloat, centerY: CGFloat, radius: CGFloat) -> CGRect {
            CGRect(x: originX + (centerX - radius) * scale, y: originY + (centerY - radius) * scale,
                   width: radius * 2 * scale, height: radius * 2 * scale)
        }
        var path = Path()
        path.addEllipse(in: circle(centerX: 50, centerY: 50, radius: 44))
        path.addEllipse(in: circle(centerX: 53, centerY: 47, radius: 39))
        return path
    }
}

struct ChroniclesRing: View {
    var size: CGFloat = 64
    /// A soft glow behind the ring (the Sam avatar).
    var glows = false

    var body: some View {
        ChroniclesRingShape()
            .fill(LinearGradient(colors: [Theme.accentBright, Theme.accent, Theme.accentDeep.opacity(0.55)],
                                 startPoint: .bottomLeading, endPoint: .topTrailing),
                  style: FillStyle(eoFill: true))
            .frame(width: size, height: size)
            .shadow(color: glows ? Theme.accent.opacity(0.45) : .clear, radius: size * 0.16)
            .accessibilityHidden(true)
    }
}
