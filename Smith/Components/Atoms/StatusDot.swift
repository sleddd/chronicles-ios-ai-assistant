import SwiftUI

/// A small filled dot: teal when on, grey when not.
struct StatusDot: View {
    let isOn: Bool

    var body: some View {
        Circle().fill(isOn ? Theme.accent : Theme.faint.opacity(0.7)).frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}
