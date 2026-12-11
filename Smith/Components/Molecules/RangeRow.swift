import SwiftUI

/// A slider between two words: "Playful … Romantic".
struct RangeRow: View {
    let lowLabel: String
    let highLabel: String
    @Binding var value: Double

    var body: some View {
        HStack(spacing: Theme.Space.medium) {
            SmithText(lowLabel, .body, color: Theme.soft).frame(width: 64, alignment: .leading)
            Slider(value: $value, in: 0...1).tint(Theme.accent)
            SmithText(highLabel, .body, color: Theme.soft).frame(width: 78, alignment: .trailing)
        }
        .accessibilityElement(children: .contain)
    }
}
