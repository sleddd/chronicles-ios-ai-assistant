import SwiftUI

/// A lotus drawn in thin lines: a tall middle petal, two at its sides and two low outer ones.
/// The icon beside Wellness Check-in, as in its design.
struct LotusOutlineIcon: View {
    var color: Color
    var width: CGFloat = 30
    var height: CGFloat = 22
    var lineWidth: CGFloat = 1.5

    var body: some View {
        Canvas { context, size in
            let unitX = size.width / 30, unitY = size.height / 22
            func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * unitX, y: y * unitY) }
            var petals = Path()
            // The middle petal
            petals.move(to: point(15, 20.5))
            petals.addCurve(to: point(15, 1.5), control1: point(10.5, 15), control2: point(10.5, 6))
            petals.addCurve(to: point(15, 20.5), control1: point(19.5, 6), control2: point(19.5, 15))
            // The two at its sides
            petals.move(to: point(15, 20.5))
            petals.addCurve(to: point(7.5, 6.5), control1: point(9.5, 19.5), control2: point(6.5, 13))
            petals.addCurve(to: point(12.6, 11.5), control1: point(9.6, 7.4), control2: point(11.4, 9.2))
            petals.move(to: point(15, 20.5))
            petals.addCurve(to: point(22.5, 6.5), control1: point(20.5, 19.5), control2: point(23.5, 13))
            petals.addCurve(to: point(17.4, 11.5), control1: point(20.4, 7.4), control2: point(18.6, 9.2))
            // The low outer two
            petals.move(to: point(15, 20.5))
            petals.addCurve(to: point(1.5, 11.5), control1: point(8, 20.5), control2: point(3, 17))
            petals.addCurve(to: point(7.8, 12.6), control1: point(3.8, 11.2), control2: point(6, 11.6))
            petals.move(to: point(15, 20.5))
            petals.addCurve(to: point(28.5, 11.5), control1: point(22, 20.5), control2: point(27, 17))
            petals.addCurve(to: point(22.2, 12.6), control1: point(26.2, 11.2), control2: point(24, 11.6))
            context.stroke(petals, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}
