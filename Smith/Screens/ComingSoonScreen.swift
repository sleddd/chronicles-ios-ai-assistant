import SwiftUI

/// A tab that has not been built yet.
struct ComingSoonScreen: View {
    let tab: AppTab

    var body: some View {
        ScreenTemplate(title: tab.title) {
            SurfaceCard {
                VStack(spacing: Theme.Space.medium) {
                    if tab == .health { SpaOutlineIcon(color: Theme.planAccent, size: 40, lineWidth: 1.6) }
                    else { AccentIcon(systemName: tab.icon, size: 34) }
                    SmithText("\(tab.title) is coming soon.", .heroTitle)
                    SmithText("It is not part of this version yet.", .detail)
                }
                .frame(maxWidth: .infinity).padding(.vertical, Theme.Space.extraLarge)
            }
        }
    }
}
