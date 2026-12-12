import SwiftUI

/// The top of Home: the greeting at the left and the orb (when there is an AI to talk to) at the right.
struct HomeHeader<Orb: View, BesideOrb: View>: View {
    let greeting: String
    /// The line under it: today's date, then the weather and the city when known.
    var date: String = ""
    var weatherIcon: String? = nil
    var weather: String? = nil
    var city: String? = nil
    @ViewBuilder var orb: Orb
    /// Shown just after the orb, to its right (the mute button), when there is anything.
    @ViewBuilder var besideOrb: BesideOrb

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                // Wraps between words; a name too long for its line makes it a little smaller instead
                SmithText(greeting, .homeGreeting)
                    .lineLimit(2).minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                dayLine
            }
            Spacer(minLength: HomeHeaderMetrics.orbToText)
            // Laid out at the orb's own size; its glow spills past it
            orb.frame(width: HomeHeaderMetrics.orbSize, height: HomeHeaderMetrics.orbSize)
                // Sam's latest reply while a conversation goes on, just left of the orb
                .conversationPeekBeside(orbSize: HomeHeaderMetrics.orbSize)
            besideOrb
        }
    }
}

extension HomeHeader where BesideOrb == EmptyView {
    /// A header with nothing beside the orb.
    init(greeting: String, date: String = "", weatherIcon: String? = nil, weather: String? = nil, city: String? = nil,
         @ViewBuilder orb: () -> Orb) {
        self.init(greeting: greeting, date: date, weatherIcon: weatherIcon, weather: weather, city: city,
                  orb: orb, besideOrb: { EmptyView() })
    }
}

extension HomeHeader {
    /// "Wed, Dec 10 · ☁ 54° · Portland": the date, the weather (its icon shows what it's like) and the
    /// city, as far as known. The date and temperature always show whole; a long city gives way.
    @ViewBuilder var dayLine: some View {
        HStack(spacing: 8) {
            if !date.isEmpty { SmithText(date, .homeDetail).slanted().fixedSize() }
            if let weather {
                dot
                HStack(spacing: 5) {
                    if let weatherIcon { Image(systemName: weatherIcon).font(.system(size: 14, weight: .regular)).symbolRenderingMode(.hierarchical) }
                    SmithText(weather, .homeDetail).slanted()
                }
                .foregroundStyle(Theme.homeDetail)
                .fixedSize()
            }
            if let city, !city.isEmpty { dot; SmithText(city, .homeDetail).slanted().lineLimit(1) }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private var dot: some View { SmithText("·", .homeDetail) }
}

/// The Home header's measurements, in points.
enum HomeHeaderMetrics {
    static let orbSize: CGFloat = 64
    static let orbToText: CGFloat = 23
}

extension View {
    /// Leans words over like italic type. Open Sans is bundled upright only, so the system can't
    /// make it italic itself; this slants what's drawn by about ten degrees.
    /// It leans about its middle, so lines of a long text stay in place on the left.
    func slanted() -> some View {
        visualEffect { content, geometry in
            content.transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.18, d: 1, tx: 0.18 * geometry.size.height / 2, ty: 0))
        }
    }
}
