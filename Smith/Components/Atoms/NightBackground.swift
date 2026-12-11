import SwiftUI

/// The background of the unlock screen: the app's own dark charcoal page, with only a faint
/// trace of teal at the top left and the bottom right, so it feels like the rest of the app.
struct NightBackground: View {
    var body: some View {
        GeometryReader { proxy in
            let reach = max(proxy.size.width, proxy.size.height)
            ZStack {
                Theme.canvasDeep
                RadialGradient(colors: [Theme.nightTeal.opacity(0.32), Theme.nightTeal.opacity(0)], center: UnitPoint(x: -0.05, y: 0.04), startRadius: 0, endRadius: reach * 0.5)
                RadialGradient(colors: [Theme.nightTeal.opacity(0.2), Theme.nightTeal.opacity(0)], center: UnitPoint(x: 1.05, y: 0.95), startRadius: 0, endRadius: reach * 0.4)
                // A slow fall from a touch lighter at the top to the page's own black at the foot
                LinearGradient(colors: [.white.opacity(0.025), .clear], startPoint: .top, endPoint: .center)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
