import SwiftUI

/// A heading over a group of rows ("Current Summary"), with an optional action at the end.
struct SectionHeading: View {
    let title: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack {
            SmithText(title, .sectionTitle)
            Spacer()
            if let actionTitle, let action {
                Button(action: action) { Text(verbatim: actionTitle).font(Theme.openSans(14, .medium)).foregroundStyle(Theme.accent) }
                    .buttonStyle(.tap)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }
}
