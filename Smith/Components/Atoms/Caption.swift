import SwiftUI
import SmithCore

/// Small print: the notes under settings, the labels over parts of a card. Written as
/// ordinary sentences (no capitals, no letter spacing), two points up from the size asked
/// for, which was chosen when these were set in capitals.
struct Caption: View {
    let text: String
    var size: CGFloat = 10
    var color: Color = Theme.dim
    init(_ text: String, size: CGFloat = 10, color: Color = Theme.dim) { self.text = text; self.size = size; self.color = color }
    var body: some View {
        Text(text).font(Theme.rounded(max(size + 2, 12))).foregroundStyle(color)
    }
}
