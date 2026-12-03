import SwiftUI

/// An envelope sealed with a heart: the outline, the flap's two edges, and a small
/// heart where they meet. Drawn as lines, to be stroked.
struct LetterHeart: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addRoundedRect(in: rect, cornerSize: CGSize(width: rect.height * 0.06, height: rect.height * 0.06))

        // The heart, a little above the middle
        let w = rect.width * 0.2, h = rect.height * 0.3
        let c = CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.52)
        let top = CGPoint(x: c.x, y: c.y - h * 0.22)
        let bottom = CGPoint(x: c.x, y: c.y + h * 0.5)
        p.move(to: bottom)
        p.addCurve(to: CGPoint(x: c.x - w * 0.5, y: c.y - h * 0.2),
                   control1: CGPoint(x: c.x - w * 0.2, y: c.y + h * 0.3), control2: CGPoint(x: c.x - w * 0.5, y: c.y + h * 0.08))
        p.addCurve(to: top,
                   control1: CGPoint(x: c.x - w * 0.5, y: c.y - h * 0.6), control2: CGPoint(x: c.x - w * 0.08, y: c.y - h * 0.56))
        p.addCurve(to: CGPoint(x: c.x + w * 0.5, y: c.y - h * 0.2),
                   control1: CGPoint(x: c.x + w * 0.08, y: c.y - h * 0.56), control2: CGPoint(x: c.x + w * 0.5, y: c.y - h * 0.6))
        p.addCurve(to: bottom,
                   control1: CGPoint(x: c.x + w * 0.5, y: c.y + h * 0.08), control2: CGPoint(x: c.x + w * 0.2, y: c.y + h * 0.3))
        p.closeSubpath()

        // The flap: from each top corner down to the heart's side
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: c.x - w * 0.5, y: c.y - h * 0.12))
        p.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: c.x + w * 0.5, y: c.y - h * 0.12))
        return p
    }
}
