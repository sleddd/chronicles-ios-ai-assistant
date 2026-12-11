import SwiftUI

/// The round box beside something to tick: empty, or filled teal with a tick.
struct CheckCircle: View {
    let isDone: Bool
    var isEnabled = true
    var size: CGFloat = 26
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().stroke(isDone ? Theme.accent : Theme.soft.opacity(0.7), lineWidth: 1.6)
                if isDone {
                    Circle().fill(Theme.accent)
                    Image(systemName: "checkmark").font(.system(size: size * 0.46, weight: .bold)).foregroundStyle(Theme.canvas)
                }
            }
            .frame(width: size, height: size)
            .padding(6).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(isDone ? "Done" : "Not done")
        .accessibilityAddTraits(.isButton)
    }
}
