import SwiftUI

/// A label over a field: "Signed by", "Who they are".
struct LabeledField<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            SmithText(label, .rowTitle)
            content
        }
    }
}

/// The box a field sits in.
extension View {
    func fieldSurface() -> some View {
        padding(.horizontal, Theme.Space.large).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
    }
}
