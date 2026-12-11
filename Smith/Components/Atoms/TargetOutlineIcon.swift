import SwiftUI

/// A target drawn in thin lines: an outer ring, an inner ring and a dot. The icon beside
/// Today's Focus, as in its design.
struct TargetOutlineIcon: View {
    var color: Color
    var size: CGFloat = 26
    var lineWidth: CGFloat = 1.6

    var body: some View {
        ZStack {
            Circle().stroke(color, lineWidth: lineWidth)
            Circle().stroke(color, lineWidth: lineWidth).padding(size * 0.22)
            Circle().fill(color).padding(size * 0.36)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
