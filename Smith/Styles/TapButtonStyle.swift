import SwiftUI
import SmithCore

/// Smith's plain button: no chrome, and the whole of its label takes the click, with a
/// little room around it. (The system's plain style only takes clicks on what is drawn,
/// so a thin icon could be clicked only on its own strokes.)
struct TapButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            configuration.label
                // The room around it counts as the button, without moving anything
                .padding(TapButtonStyle.reach).contentShape(Rectangle()).padding(-TapButtonStyle.reach)
                .opacity(!isEnabled ? 0.5 : configuration.isPressed ? 0.6 : 1)
        }
    }

    static let reach: CGFloat = 6
}

extension ButtonStyle where Self == TapButtonStyle {
    static var tap: TapButtonStyle { TapButtonStyle() }
}
