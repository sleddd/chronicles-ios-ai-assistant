import SwiftUI

/// A smiling face drawn in thin lines: the icon beside Mood.
struct FaceOutlineIcon: View {
    var color: Color
    var size: CGFloat = 23
    var lineWidth: CGFloat = 1.6

    var body: some View {
        Canvas { context, canvasSize in
            let inset = lineWidth / 2
            let face = CGRect(x: inset, y: inset, width: canvasSize.width - lineWidth, height: canvasSize.height - lineWidth)
            context.stroke(Path(ellipseIn: face), with: .color(color), lineWidth: lineWidth)
            let unit = canvasSize.width / 24
            for eyeX in [8.6, 15.4] {
                let eye = CGRect(x: eyeX * unit - 1.1 * unit, y: 8.6 * unit, width: 2.2 * unit, height: 2.2 * unit)
                context.fill(Path(ellipseIn: eye), with: .color(color))
            }
            var smile = Path()
            smile.move(to: CGPoint(x: 7.6 * unit, y: 14.2 * unit))
            smile.addQuadCurve(to: CGPoint(x: 16.4 * unit, y: 14.2 * unit), control: CGPoint(x: 12 * unit, y: 19 * unit))
            context.stroke(smile, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
