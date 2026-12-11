import SwiftUI

/// Text in one of the named styles (Work Sans). The only way a screen sets type.
struct SmithText: View {
    let text: String
    var style: SmithTextStyle
    var color: Color?

    init(_ text: String, _ style: SmithTextStyle = .body, color: Color? = nil) {
        self.text = text; self.style = style; self.color = color
    }

    var body: some View {
        Text(verbatim: text).font(style.font).foregroundStyle(color ?? style.color)
    }
}
