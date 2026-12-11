import SwiftUI

/// A row with a switch at the end: a title, a line under it, and the switch.
struct ToggleRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 6) {
                SmithText(title, .rowTitle)
                if let detail { SmithText(detail, .detail).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .toggleStyle(.trailingSwitch)
        .padding(.vertical, 12)
    }
}
