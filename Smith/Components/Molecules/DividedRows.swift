import SwiftUI

/// Rows one under another, each with room above and below it and a thin line between them.
struct DividedRows<Content: View>: View {
    /// Room above and below each row, in points.
    var rowPadding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        Group(subviews: content) { rows in
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Rectangle().fill(Theme.planDivider).frame(height: 1) }
                    row.padding(.vertical, rowPadding)
                }
            }
        }
    }
}
