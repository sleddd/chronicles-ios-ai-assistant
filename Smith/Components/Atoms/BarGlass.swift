import SwiftUI

/// The ground under a bar along the edge of the screen (the message bar, the tab bar): the page's
/// own dark colour, so the bar sits on the page with no strip of a different shade.
struct BarGlass: View {
    var body: some View {
        Theme.canvasDeep.opacity(0.96).accessibilityHidden(true)
    }
}
