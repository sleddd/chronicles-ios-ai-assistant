import SwiftUI

/// A field's name on the entry card, as Chronicles' card labels: small tracked capitals in a quiet grey
/// (Open Sans 12, weight 600, 0.12em apart).
struct EntryLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(verbatim: text.uppercased())
            .font(Theme.openSans(12, weightValue: 600))
            .tracking(12 * 0.12)
            .foregroundStyle(EntryStyle.textMuted)
            .accessibilityLabel(text)
    }
}
