import SwiftUI

/// An envelope sealed with a heart: the outline, the flap's two edges, and a small
/// heart where they meet. Drawn as lines, to be stroked.
struct LetterHeart: Shape {
    func path(in rect: CGRect) -> Path {
        var envelope = Path()
        envelope.addRoundedRect(in: rect, cornerSize: CGSize(width: rect.height * 0.06, height: rect.height * 0.06))

        // The heart, a little above the middle
        let heartWidth = rect.width * 0.2, heartHeight = rect.height * 0.3
        let heartCenter = CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.52)
        let top = CGPoint(x: heartCenter.x, y: heartCenter.y - heartHeight * 0.22)
        let bottom = CGPoint(x: heartCenter.x, y: heartCenter.y + heartHeight * 0.5)
        envelope.move(to: bottom)
        envelope.addCurve(to: CGPoint(x: heartCenter.x - heartWidth * 0.5, y: heartCenter.y - heartHeight * 0.2),
                   control1: CGPoint(x: heartCenter.x - heartWidth * 0.2, y: heartCenter.y + heartHeight * 0.3), control2: CGPoint(x: heartCenter.x - heartWidth * 0.5, y: heartCenter.y + heartHeight * 0.08))
        envelope.addCurve(to: top,
                   control1: CGPoint(x: heartCenter.x - heartWidth * 0.5, y: heartCenter.y - heartHeight * 0.6), control2: CGPoint(x: heartCenter.x - heartWidth * 0.08, y: heartCenter.y - heartHeight * 0.56))
        envelope.addCurve(to: CGPoint(x: heartCenter.x + heartWidth * 0.5, y: heartCenter.y - heartHeight * 0.2),
                   control1: CGPoint(x: heartCenter.x + heartWidth * 0.08, y: heartCenter.y - heartHeight * 0.56), control2: CGPoint(x: heartCenter.x + heartWidth * 0.5, y: heartCenter.y - heartHeight * 0.6))
        envelope.addCurve(to: bottom,
                   control1: CGPoint(x: heartCenter.x + heartWidth * 0.5, y: heartCenter.y + heartHeight * 0.08), control2: CGPoint(x: heartCenter.x + heartWidth * 0.2, y: heartCenter.y + heartHeight * 0.3))
        envelope.closeSubpath()

        // The flap: from each top corner down to the heart's side
        envelope.move(to: CGPoint(x: rect.minX, y: rect.minY))
        envelope.addLine(to: CGPoint(x: heartCenter.x - heartWidth * 0.5, y: heartCenter.y - heartHeight * 0.12))
        envelope.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        envelope.addLine(to: CGPoint(x: heartCenter.x + heartWidth * 0.5, y: heartCenter.y - heartHeight * 0.12))
        return envelope
    }
}
