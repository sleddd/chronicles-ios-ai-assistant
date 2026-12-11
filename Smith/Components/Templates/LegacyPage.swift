import SwiftUI

/// An earlier page (Today, Goals, Reminders, Me, the older settings cards) shown under the
/// redesign's title bar, until each gets its own redesigned screen.
struct LegacyPage<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss
    @State private var pageWidth: CGFloat = 0
    private var margin: CGFloat { Theme.pageMargin(forWidth: pageWidth) }

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                ScreenTitleBar(title: title, showsBack: true)
                    .padding(.horizontal, margin).padding(.top, Theme.Space.medium)
                content
                    .environment(\.pageClose, { dismiss() })
                    .environment(\.hidesPageTitle, true)
                    .padding(.horizontal, margin).padding(.top, Theme.Space.large)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { newWidth in
                if abs(newWidth - pageWidth) >= 1 { pageWidth = newWidth }
            }
        }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #else
        .toolbar(.hidden)
        #endif
        .foregroundStyle(Theme.text)
    }
}
