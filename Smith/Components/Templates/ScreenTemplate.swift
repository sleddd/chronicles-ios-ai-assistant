import SwiftUI

/// The frame every screen shares: the page, a title bar, optional tabs, and the scrolling
/// content, the whole width of the screen with Home's side margins (wider on an iPad).
struct ScreenTemplate<Header: View, Content: View>: View {
    @Environment(AppModel.self) private var app
    let title: String
    var showsBack = false
    /// Their Chronicles wallpaper behind the title and tabs, fading into the page (as on Home).
    var showsWallpaper = false
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content
    /// How wide the page is, for its side margins (whole points, so a scroll bar can't loop it).
    @State private var pageWidth: CGFloat = 0
    private var margin: CGFloat { Theme.pageMargin(forWidth: pageWidth) }

    var body: some View {
        ZStack(alignment: .top) {
            ScreenBackground()
            if showsWallpaper {
                WallpaperHero(wallpaperID: app.store.settings.chroniclesWallpaper,
                              server: app.store.settings.chroniclesServer ?? ChroniclesConnection.defaultServer,
                              ownPhoto: app.chronicles.wallpaperPhoto)
                    .frame(height: Self.wallpaperHeight)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
            }
            VStack(spacing: 0) {
                VStack(spacing: Theme.Space.small) {
                    ScreenTitleBar(title: title, showsBack: showsBack)
                    header
                }
                .padding(.horizontal, margin).padding(.top, Theme.Space.medium)
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.large) { content }
                        .padding(.horizontal, margin).padding(.top, Theme.Space.large).padding(.bottom, Theme.Space.huge)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.hidden)
            }
            .frame(maxWidth: .infinity)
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

extension ScreenTemplate {
    /// How tall the wallpaper behind the title and tabs is.
    static var wallpaperHeight: CGFloat { 170 }
}

extension ScreenTemplate where Header == EmptyView {
    init(title: String, showsBack: Bool = false, @ViewBuilder content: () -> Content) {
        self.init(title: title, showsBack: showsBack, header: { EmptyView() }, content: content)
    }
}
