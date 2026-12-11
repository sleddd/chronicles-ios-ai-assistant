import SwiftUI

/// A reply laid out from its Markdown: paragraphs, headings, bullet and numbered lists, quotes,
/// code and dividers, one under another, in the bubble's own type.
struct ReplyText: View {
    let blocks: [EmoteText.FormattedBlock]
    var fontSize: CGFloat = 17
    var lineSpacing: CGFloat = 7

    /// Room between blocks, and how far each level of a list is indented.
    static let blockSpacing: CGFloat = 10
    static let indentPerDepth: CGFloat = 18

    var body: some View {
        VStack(alignment: .leading, spacing: Self.blockSpacing) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private func blockView(_ block: EmoteText.FormattedBlock) -> some View {
        switch block {
        case .paragraph(let text):
            wrapping(Text(text))
        case .heading(let level, let text):
            wrapping(Text(text).font(Theme.rounded(level <= 2 ? fontSize + 3 : fontSize + 1, .semibold)))
                .padding(.top, 2)
        case .bullet(let depth, let text):
            listItem(marker: depth == 0 ? "•" : "◦", depth: depth, text: text)
        case .numbered(let depth, let number, let text):
            listItem(marker: "\(number).", depth: depth, text: text)
        case .quote(let text):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(Theme.teal.opacity(0.55)).frame(width: 3)
                wrapping(Text(text).italic()).foregroundStyle(Theme.faint)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .code(let code):
            Text(verbatim: code)
                .font(.system(size: fontSize - 2, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
        case .divider:
            Hairline().padding(.vertical, 2)
        }
    }

    private func listItem(marker: String, depth: Int, text: AttributedString) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: marker).monospacedDigit().foregroundStyle(Theme.faint)
            wrapping(Text(text))
        }
        .padding(.leading, CGFloat(depth) * Self.indentPerDepth)
    }

    /// Text that wraps onto as many lines as it needs, with the bubble's line spacing.
    private func wrapping(_ text: Text) -> some View {
        text.lineSpacing(lineSpacing).fixedSize(horizontal: false, vertical: true)
    }
}
