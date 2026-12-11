import SwiftUI

/// A drinking glass drawn in thin lines, a little water in it: the icon beside Water.
struct GlassOutlineIcon: View {
    var color: Color
    var width: CGFloat = 18
    var height: CGFloat = 22
    var lineWidth: CGFloat = 1.6

    var body: some View {
        Canvas { context, size in
            let inset = lineWidth / 2
            let topWidth = size.width - lineWidth, bottomWidth = topWidth * 0.72
            let bottomLeft = (size.width - bottomWidth) / 2
            var glass = Path()
            glass.move(to: CGPoint(x: inset, y: inset))
            glass.addLine(to: CGPoint(x: bottomLeft, y: size.height - inset))
            glass.addLine(to: CGPoint(x: bottomLeft + bottomWidth, y: size.height - inset))
            glass.addLine(to: CGPoint(x: size.width - inset, y: inset))
            context.stroke(glass, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            // The water line, two fifths of the way down
            let waterY = size.height * 0.4
            let waterInset = inset + (bottomLeft - inset) * 0.4
            var water = Path()
            water.move(to: CGPoint(x: waterInset + 1, y: waterY))
            water.addLine(to: CGPoint(x: size.width - waterInset - 1, y: waterY))
            context.stroke(water, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}
