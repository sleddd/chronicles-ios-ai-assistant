import SwiftUI

/// A panel holding rows one under another. Like a Chronicles widget it can open with a header
/// (an icon and a thin title over a hairline); the lines between rows are inset from both sides.
struct RowGroup<Content: View>: View {
    var title: String?
    var icon: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            if let title { PanelHeader(title: title, icon: icon) }
            Group(subviews: content) { rows in
                ForEach(rows.indices, id: \.self) { rowIndex in
                    rows[rowIndex]
                    if rowIndex < rows.count - 1 { Hairline() }
                }
            }
        }
        .surface()
    }
}
