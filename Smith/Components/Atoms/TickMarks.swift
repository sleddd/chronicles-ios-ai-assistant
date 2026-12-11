import SwiftUI

/// A round tick box: a thin grey ring, filled lavender with a tick once done.
struct TickCircle: View {
    let isDone: Bool
    /// About the height of the 17-point words beside it.
    var size: CGFloat = 18

    var body: some View {
        ZStack {
            Circle().stroke(isDone ? Theme.planAccent : Theme.planRing, lineWidth: 1.3)
            if isDone {
                Circle().fill(Theme.planAccent)
                Image(systemName: "checkmark").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(Theme.planButtonText)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A square tick box (for a list item): a thin grey rounded square, filled lavender with a tick once got.
struct TickSquare: View {
    let isDone: Bool
    var size: CGFloat = 16

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
        ZStack {
            shape.stroke(isDone ? Theme.planAccent : Theme.planRing, lineWidth: 1.3)
            if isDone {
                shape.fill(Theme.planAccent)
                Image(systemName: "checkmark").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(Theme.planButtonText)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A row of small rounded squares, one a day oldest first: lavender for a day the habit was kept.
struct DayStrip: View {
    let days: [Bool]

    var body: some View {
        HStack(spacing: 7) {
            ForEach(Array(days.enumerated()), id: \.offset) { _, kept in
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(kept ? Theme.planAccent : Theme.planEmptyDay)
                    .frame(width: 22, height: 22)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Kept \(days.filter { $0 }.count) of the last \(days.count) days")
    }
}
