import SwiftUI

/// An earlier page (Today, Goals, Reminders, Me, the older settings cards) shown under the
/// redesign's title bar, until each gets its own redesigned screen.
struct LegacyPage<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                ScreenTitleBar(title: title, showsBack: true)
                    .padding(.horizontal, Theme.Space.extraLarge).padding(.top, Theme.Space.medium)
                    .frame(maxWidth: Theme.contentColumn)
                content
                    .environment(\.pageClose, { dismiss() })
                    .environment(\.hidesPageTitle, true)
                    .padding(.horizontal, Theme.Space.extraLarge).padding(.top, Theme.Space.large)
                    .frame(maxWidth: Theme.contentColumn)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #else
        .toolbar(.hidden)
        #endif
        .foregroundStyle(Theme.text)
    }
}
