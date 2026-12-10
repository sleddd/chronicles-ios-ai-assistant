import SwiftUI
import SmithCore

extension View {
    /// The box a typing field sits in on the settings pages: darker than its card, with an edge.
    func fieldBox() -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return padding(.horizontal, 14).padding(.vertical, 10)
            .background(Color.black.opacity(0.4), in: shape).overlay(shape.stroke(.white.opacity(0.12)))
    }
}


extension View {
    /// The glass card used on the home and letters pages: faint fill, hairline edge.
    func smithCard(radius: CGFloat = 24) -> some View {
        self
            .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .background(.ultraThinMaterial.opacity(0.5), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(.white.opacity(0.09)))
    }
}
