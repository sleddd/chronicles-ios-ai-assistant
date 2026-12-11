import SwiftUI
import SmithCore

extension View {
    /// The box a typing field sits in on the settings pages: a touch darker than its card, with a
    /// fine edge, rounded like the cards.
    func fieldBox() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return padding(.horizontal, 16).frame(minHeight: 46)
            .font(Theme.openSans(17))
            .background(Color.black.opacity(0.28), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.1), lineWidth: 1))
    }
}


extension View {
    /// The card used on the older pages: Chronicles' flat panel, a solid colour with no edge.
    func smithCard(radius: CGFloat = 12) -> some View {
        background(Theme.surface, in: RoundedRectangle(cornerRadius: min(radius, 12), style: .continuous))
    }
}
