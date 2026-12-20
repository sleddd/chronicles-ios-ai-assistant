import Foundation
import Observation
import SwiftUI
import WebKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The one web view that runs the Chronicles client, with its scheme handler,
/// bridge and delegates. The app keeps one for its whole life.
@Observable
final class WebShell: NSObject {
    /// The client's current route, as `nav.setRoute` last reported it.
    private(set) var currentRoute = "/"
    /// The page's own theme (Chronicles' setting may differ from the system's); nil until it has one.
    private(set) var pageColorScheme: ColorScheme?
    /// The person's accent as the page draws it in this theme; nil until known.
    private(set) var pageAccent: Color?
    /// The assistant's name, for the Sam tab ("Sam" until the client says).
    private(set) var assistantName = "Sam"
    /// The assistant's avatar picture in the bundled client; nil: the standard drawn orb.
    private(set) var assistantArt: URL?
    /// The avatar's look id (e.g. familiar_sculpted), for the face drawn over its picture.
    private(set) var assistantLook = ""
    /// What the assistant is doing: "idle", "listening" (the microphone is open) or "thinking".
    private(set) var assistantState = "idle"
    /// Listening is switched on (also while a reply is on its way).
    private(set) var assistantListeningOn = false
    /// The journal is open (signed in and unlocked): the tab bar shows only then.
    private(set) var signedIn = false

    @ObservationIgnored let webView: WKWebView
    @ObservationIgnored private let schemeHandler: SchemeHandler
    @ObservationIgnored private let bridge: Bridge

    static let startURL: URL = {
        let path = ShellConfig.isSelfTest
            ? (ShellConfig.selfTestUsesMicrophone ? "/__selftest?mic=1" : "/__selftest")
            : ShellConfig.startRoute
        return URL(string: "\(ShellConfig.origin)\(path)")!
    }()

    override init() {
        let schemeHandler = SchemeHandler()
        let bridge = Bridge(services: NativeServices())
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: ShellConfig.scheme)
        configuration.websiteDataStore = .default()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.mediaTypesRequiringUserActionForPlayback = []
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        #endif
        let controller = configuration.userContentController
        controller.addUserScript(WKUserScript(source: bridge.injectionScript(), injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: Bridge.lookWatcherScript, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true))
        if ShellConfig.forwardsConsole {
            controller.addUserScript(WKUserScript(source: Bridge.consoleForwardingScript, injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: true))
        }
        controller.add(bridge, name: Bridge.handlerName)

        webView = WKWebView(frame: .zero, configuration: configuration)
        self.schemeHandler = schemeHandler
        self.bridge = bridge
        super.init()

        bridge.webView = webView
        bridge.onRouteChange = { [weak self] route in self?.currentRoute = route }
        bridge.onLookChange = { [weak self] theme, accent in
            self?.pageColorScheme = theme == "dark" ? .dark : theme == "light" ? .light : nil
            self?.pageAccent = PageColor.parse(accent)
        }
        bridge.onAssistantChange = { [weak self] name, artPath, look in
            self?.assistantName = name
            self?.assistantLook = look
            self?.assistantArt = artPath.flatMap { path in
                SchemeHandler.appRoot?.appendingPathComponent(String(path.drop(while: { $0 == "/" })))
            }
        }
        bridge.onAssistantActivity = { [weak self] state, listeningOn in
            self?.assistantState = ShellConfig.previewAssistantState ?? state
            self?.assistantListeningOn = listeningOn
        }
        bridge.onSignedInChange = { [weak self] signedIn in self?.signedIn = signedIn || ShellConfig.previewsTabBar }
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        #if DEBUG
        webView.isInspectable = true
        #endif
        #if os(iOS)
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        #else
        webView.setValue(false, forKey: "drawsBackground")
        #endif

        ShellLog.info("Loading \(Self.startURL.absoluteString); API server \(ShellConfig.serverURL.absoluteString)")
        webView.load(URLRequest(url: Self.startURL))
    }

    // MARK: Native → page

    /// A tab was tapped: the client moves there (`nav.go`). Before the client
    /// listens for events, the route is loaded directly.
    func go(to route: String) {
        // The plus: a new entry. The assistant's tab: the chat opens and listens (with the chat
        // open, listening goes on or off). Neither is a page of its own
        if route == PhoneTabBar.newEntryRoute {
            sendTabEvent("entry.new", otherwiseLoad: "/journal")
            return
        }
        if route == PhoneTabBar.assistantRoute {
            sendTabEvent("assistant.tap", otherwiseLoad: PhoneTabBar.assistantRoute)
            return
        }
        currentRoute = route
        bridge.sendEvent("nav.go", payload: ["route": route]) { [weak self] delivered in
            guard !delivered, let self, let url = URL(string: "\(ShellConfig.origin)\(route)") else { return }
            self.webView.load(URLRequest(url: url))
        }
    }

    /// Sends a tab's event; before the client listens for events, its page is loaded instead.
    private func sendTabEvent(_ name: String, otherwiseLoad route: String) {
        bridge.sendEvent(name) { [weak self] delivered in
            guard !delivered, let self, let url = URL(string: "\(ShellConfig.origin)\(route)") else { return }
            self.webView.load(URLRequest(url: url))
        }
    }

    func appCameToForeground() { bridge.sendEvent("app.foreground") }
    func appWentToBackground() { bridge.sendEvent("app.background") }

    static func isAppURL(_ url: URL?) -> Bool {
        url?.scheme?.lowercased() == ShellConfig.scheme && url?.host?.lowercased() == ShellConfig.host
    }
}

// MARK: - Navigation: the app stays on smith://app; everything else opens outside

extension WebShell: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url
        if Self.isAppURL(url) || url?.scheme == "about" || url?.scheme == "blob" || url?.scheme == "data" {
            decisionHandler(.allow)
            return
        }
        if let url, navigationAction.targetFrame?.isMainFrame ?? true {
            Bridge.openOutside(url)
        }
        decisionHandler(.cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ShellLog.info("The web content process ended; reloading")
        webView.reload()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        ShellLog.info("Navigation failed: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        ShellLog.info("Navigation failed to start: \(error.localizedDescription)")
    }
}

// MARK: - Pop-ups, permissions, dialogs and file pickers

extension WebShell: WKUIDelegate {
    /// `target="_blank"` and `window.open`: opened outside, never a second web view.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, !Self.isAppURL(url) { Bridge.openOutside(url) }
        return nil
    }

    /// The microphone (and camera) for the app's own page only.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        let isApp = origin.protocol == ShellConfig.scheme && origin.host == ShellConfig.host && frame.isMainFrame
        decisionHandler(isApp ? .grant : .deny)
    }

    #if os(iOS)
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(alert, from: webView, otherwise: completionHandler)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(alert, from: webView) { completionHandler(false) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void) {
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in
            completionHandler(alert?.textFields?.first?.text ?? "")
        })
        present(alert, from: webView) { completionHandler(nil) }
    }

    private func present(_ alert: UIAlertController, from webView: WKWebView, otherwise: @escaping () -> Void) {
        guard let presenter = Bridge.topViewController(from: webView.window?.rootViewController) else {
            otherwise()
            return
        }
        presenter.present(alert, animated: true)
    }
    #else
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        completionHandler(alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil)
    }

    /// `<input type="file">` (photos for entries) on the Mac.
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.begin { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }
    #endif
}
