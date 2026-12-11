import SwiftUI

/// What used to be a card. Groups now sit straight on the black page, with no box, fill or edge:
/// this keeps the call sites, and draws nothing behind the content.
struct SurfaceStyle: ViewModifier {
    var radius: CGFloat
    var glows: Bool

    func body(content: Content) -> some View { content }
}

extension View {
    func surface(radius: CGFloat = Theme.Radius.card, glows: Bool = false) -> some View {
        modifier(SurfaceStyle(radius: radius, glows: glows))
    }
}

/// A padded group of content.
struct SurfaceCard<Content: View>: View {
    var glows = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.vertical, Theme.Space.small)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
