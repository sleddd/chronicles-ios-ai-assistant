import SwiftUI

/// A stop on a vertical timeline: a rounded card with a dot on the rail to its left, or, when
/// plain, just its content beside the dot with no card behind it.
/// The height follows the content (no fixed heights, shadows or truncation).
/// Measured from the Today's Plan design.
struct TimelineCard<Content: View>: View {
    /// Room inside the card. Work Sans sits high in its line, so the top is less than the bottom.
    var insets = EdgeInsets(top: 10, leading: 25, bottom: 16, trailing: 25)
    /// No card behind it: the content sits straight on the page beside its dot.
    var isPlain = false
    @ViewBuilder var content: Content

    private let cornerRadius: CGFloat = 14
    private let dotSize: CGFloat = 15
    private let dotCenterFromCardTop: CGFloat = 23.5

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(insets)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isPlain ? Color.clear : Theme.planCard, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(alignment: .topLeading) {
                Circle().fill(Theme.planAccent).frame(width: dotSize, height: dotSize)
                    .offset(x: TimelineMetrics.railCenter - TimelineMetrics.cardsInset - dotSize / 2,
                            y: dotCenterFromCardTop - dotSize / 2)
                    .accessibilityHidden(true)
            }
    }
}

/// Where the rail runs and how far the cards are set in from the left.
enum TimelineMetrics {
    static let cardsInset: CGFloat = 43.5
    static let railCenter: CGFloat = 12
    static let railWidth: CGFloat = 1.5
}

/// The cards of a timeline, 16.5 apart and set in from the left, with a rail behind the dots
/// running from the top of the first card to the bottom of the last.
struct TimelineList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16.5) { content }
            .padding(.leading, TimelineMetrics.cardsInset)
            .background(alignment: .leading) {
                Rectangle().fill(Theme.planAccent).frame(width: TimelineMetrics.railWidth)
                    .offset(x: TimelineMetrics.railCenter - TimelineMetrics.railWidth / 2)
                    .accessibilityHidden(true)
            }
    }
}
