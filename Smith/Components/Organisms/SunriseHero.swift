import SwiftUI

/// Rolling hills as one outline: a few sine waves added together.
private struct Ridge: Shape {
    var baseline: CGFloat
    var height: CGFloat
    var phase: Double
    var detail: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        let steps = 120
        for step in 0...steps {
            let across = Double(step) / Double(steps)
            let wave = sin(across * 5 + phase) * 0.55 + sin(across * 11 + phase * 2.3) * 0.3 + sin(across * 23 + phase * 0.7) * detail
            let y = rect.minY + rect.height * (baseline - height * CGFloat(wave))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * CGFloat(across), y: y))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// A drawn sunrise over mountains: the picture behind Home's greeting and the cards that
/// carry a photograph in the design. Pure shapes, so it needs no image file.
struct SunriseHero: View {
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                LinearGradient(stops: [
                    .init(color: Color(red: 0.05, green: 0.07, blue: 0.11), location: 0),
                    .init(color: Color(red: 0.16, green: 0.16, blue: 0.26), location: 0.38),
                    .init(color: Color(red: 0.55, green: 0.30, blue: 0.28), location: 0.66),
                    .init(color: Color(red: 0.93, green: 0.55, blue: 0.27), location: 0.82),
                    .init(color: Color(red: 0.98, green: 0.74, blue: 0.42), location: 1),
                ], startPoint: .top, endPoint: .bottom)
                // The sun, low on the horizon, and the glow round it
                RadialGradient(colors: [Color(red: 1, green: 0.9, blue: 0.65).opacity(0.95), Color(red: 1, green: 0.7, blue: 0.35).opacity(0.45), .clear],
                               center: UnitPoint(x: 0.62, y: 0.78), startRadius: 2, endRadius: proxy.size.width * 0.5)
                Ridge(baseline: 0.78, height: 0.16, phase: 0.6, detail: 0.08)
                    .fill(LinearGradient(colors: [Color(red: 0.25, green: 0.22, blue: 0.33), Color(red: 0.12, green: 0.13, blue: 0.2)], startPoint: .top, endPoint: .bottom))
                Ridge(baseline: 0.88, height: 0.12, phase: 2.4, detail: 0.1)
                    .fill(LinearGradient(colors: [Color(red: 0.1, green: 0.12, blue: 0.17), Color(red: 0.05, green: 0.07, blue: 0.1)], startPoint: .top, endPoint: .bottom))
                // Fades into the page below
                LinearGradient(colors: [.clear, Theme.canvas], startPoint: UnitPoint(x: 0.5, y: 0.7), endPoint: .bottom)
            }
        }
        .accessibilityHidden(true)
    }
}
