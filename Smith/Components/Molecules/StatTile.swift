import SwiftUI

/// A figure over its name with a thin progress bar: "0/9 Plan".
struct StatTile: View {
    let value: String
    let label: String
    var fraction: Double
    var tint: Color = Theme.accent
    var action: (() -> Void)?

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: value).font(Theme.workSans(26, .light)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
            SmithText(label, .detail)
            ProgressRule(fraction: fraction, tint: tint).padding(.top, 6)
        }
        .padding(Theme.Space.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(radius: Theme.Radius.tile)
        if let action {
            Button(action: action) { content }.buttonStyle(.tap)
        } else { content }
    }
}
