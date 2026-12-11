import SwiftUI

/// The frame every screen shares: the page, a title bar, optional tabs, and a scrolling
/// column of content kept to a phone-shaped width.
struct ScreenTemplate<Header: View, Content: View>: View {
    @Environment(AppModel.self) private var app
    let title: String
    var showsBack = false
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                VStack(spacing: Theme.Space.small) {
                    ScreenTitleBar(title: title, showsBack: showsBack)
                    header
                }
                .padding(.horizontal, Theme.Space.extraLarge).padding(.top, Theme.Space.medium)
                .frame(maxWidth: Theme.contentColumn)
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.large) { content }
                        .padding(.horizontal, Theme.Space.extraLarge).padding(.top, Theme.Space.large).padding(.bottom, Theme.Space.huge)
                        .frame(maxWidth: Theme.contentColumn)
                        .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
            }
            .frame(maxWidth: .infinity)
        }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #else
        .toolbar(.hidden)
        #endif
        .foregroundStyle(Theme.text)
    }
}

extension ScreenTemplate where Header == EmptyView {
    init(title: String, showsBack: Bool = false, @ViewBuilder content: () -> Content) {
        self.init(title: title, showsBack: showsBack, header: { EmptyView() }, content: content)
    }
}
