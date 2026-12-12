import SwiftUI

/// Room for an answer in their own words: an optional label over a box that grows as they write.
struct WrittenAnswerField: View {
    var label: String?
    let placeholder: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            if let label { SmithText(label, .rowTitle) }
            TextField("", text: $text, prompt: Text(verbatim: placeholder).foregroundStyle(Theme.faint), axis: .vertical)
                .textFieldStyle(.plain)
                .font(Theme.openSans(16)).foregroundStyle(Theme.planText)
                .lineLimit(3...8)
                .fieldSurface()
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).stroke(Theme.hairline))
                .accessibilityLabel(label ?? placeholder)
        }
    }
}
