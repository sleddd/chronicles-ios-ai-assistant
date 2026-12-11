import SwiftUI

/// A calendar drawn in thin lines: a rounded page with two rings, a rule under its head and
/// two rows of dots. The icon beside Today's Plan, as in its design.
struct CalendarOutlineIcon: View {
    var color: Color
    var width: CGFloat = 23.5
    var height: CGFloat = 25.5
    var lineWidth: CGFloat = 1.6

    var body: some View {
        Canvas { context, size in
            let unitX = size.width / 24, unitY = size.height / 26
            let stroke = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            let page = CGRect(x: 1 * unitX, y: 4 * unitY, width: 22 * unitX, height: 21 * unitY)
            context.stroke(Path(roundedRect: page, cornerRadius: 3.2 * unitX, style: .continuous), with: .color(color), style: stroke)
            var lines = Path()
            for ringX in [7.5, 16.5] {
                lines.move(to: CGPoint(x: ringX * unitX, y: 1 * unitY)); lines.addLine(to: CGPoint(x: ringX * unitX, y: 7 * unitY))
            }
            lines.move(to: CGPoint(x: 1 * unitX, y: 10.5 * unitY)); lines.addLine(to: CGPoint(x: 23 * unitX, y: 10.5 * unitY))
            context.stroke(lines, with: .color(color), style: stroke)
            let dotSize = 2.1 * unitX
            for dotY in [15.2, 20.2] {
                for dotX in [7.0, 12.0, 17.0] {
                    let dot = CGRect(x: dotX * unitX - dotSize / 2, y: dotY * unitY - dotSize / 2, width: dotSize, height: dotSize)
                    context.fill(Path(roundedRect: dot, cornerRadius: dotSize * 0.3), with: .color(color))
                }
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}
