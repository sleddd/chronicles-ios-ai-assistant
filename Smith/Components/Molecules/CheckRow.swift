import SwiftUI

/// A tickable line: a round box, the words (struck through once done), a line under them, and a note at the end.
struct CheckRow: View {
    let title: String
    var detail: String?
    var trailing: String?
    let isDone: Bool
    var isEnabled = true
    let toggle: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.small) {
            CheckCircle(isDone: isDone, isEnabled: isEnabled, action: toggle)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(Theme.openSans(16, .regular)).foregroundStyle(isDone ? Theme.dim : Theme.text)
                    .strikethrough(isDone, color: Theme.dim).fixedSize(horizontal: false, vertical: true)
                if let detail { SmithText(detail, .detail) }
            }
            Spacer(minLength: Theme.Space.small)
            if let trailing { SmithText(trailing, .detail) }
        }
    }
}
