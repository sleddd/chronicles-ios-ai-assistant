#if os(macOS)
import SwiftUI
import WebKit

/// Puts the shell's one web view into the Mac's SwiftUI window. (iPhone and iPad host it in
/// UIKit: ShellViewController.)
struct WebViewContainer: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
#endif
