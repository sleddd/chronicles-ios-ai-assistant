import SwiftUI

/// The small explaining words under a setting, in the widgets' style: Open Sans, grey, with room
/// between lines. `size` is the older scale (10 the usual); it is drawn a little larger, to read.
struct Caption: View {
    let text: String
    var size: CGFloat = 10
    var color: Color = Theme.dim
    init(_ text: String, size: CGFloat = 10, color: Color = Theme.dim) { self.text = text; self.size = size; self.color = color }
    var body: some View {
        Text(text).font(Theme.openSans(max(size + 5, 13))).foregroundStyle(color == Theme.dim ? Theme.planSecondary : color)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .containerValue(\.isSettingNote, true)
    }
}
