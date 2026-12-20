import SwiftUI

@main
struct SmithApp: App {
    @State private var shell = WebShell()

    init() {
        // Line by line, so the self-test's output reaches a pipe as it happens
        setvbuf(stdout, nil, _IOLBF, 0)
    }

    var body: some Scene {
        WindowGroup {
            ShellRootView(shell: shell)
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 860)
        #endif
    }
}

/// The web view, plus the native tab bar on iPhone.
struct ShellRootView: View {
    let shell: WebShell
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var systemColorScheme

    var body: some View {
        content
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active: shell.appCameToForeground()
                case .background: shell.appWentToBackground()
                default: break
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .phone {
            VStack(spacing: 0) {
                // Under the status bar: the client pads with env(safe-area-inset-top)
                WebViewContainer(webView: shell.webView)
                    .ignoresSafeArea(.container, edges: .top)
                PhoneTabBar(currentRoute: shell.currentRoute, accent: shell.pageAccent,
                            assistantName: shell.assistantName, assistantArt: shell.assistantArt,
                            assistantLook: shell.assistantLook) { shell.go(to: $0) }
                    // The page's theme, never forced on the window: the page's own "follow the
                    // system" setting must keep seeing the system's
                    .environment(\.colorScheme, shell.pageColorScheme ?? systemColorScheme)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
        } else {
            WebViewContainer(webView: shell.webView)
                .ignoresSafeArea(.container, edges: [.top, .bottom])
        }
        #else
        WebViewContainer(webView: shell.webView)
        #endif
    }
}
