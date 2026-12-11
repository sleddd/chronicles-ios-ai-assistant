import SwiftUI

/// A spa mark in outline: three petals rising from one point, the middle one tallest and the two
/// beside it leaning out (Health's icon in the bottom bar).
struct SpaOutlineIcon: View {
    var color: Color
    var size: CGFloat = 26
    var lineWidth: CGFloat = 1.5

    var body: some View {
        Canvas { context, canvas in
            let unit = canvas.width / 24
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * unit, y: y * unit) }
            let base = point(12, 21)
            var petals = Path()
            // The middle petal, straight up
            petals.move(to: base)
            petals.addCurve(to: point(12, 3), control1: point(7, 16), control2: point(8.5, 7))
            petals.addCurve(to: base, control1: point(15.5, 7), control2: point(17, 16))
            // The left petal, leaning out
            petals.move(to: base)
            petals.addCurve(to: point(2.5, 9), control1: point(6, 20.5), control2: point(1.5, 15))
            petals.addCurve(to: base, control1: point(7.5, 9.5), control2: point(10, 15))
            // The right petal, leaning out
            petals.move(to: base)
            petals.addCurve(to: point(21.5, 9), control1: point(18, 20.5), control2: point(22.5, 15))
            petals.addCurve(to: base, control1: point(16.5, 9.5), control2: point(14, 15))
            context.stroke(petals, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
