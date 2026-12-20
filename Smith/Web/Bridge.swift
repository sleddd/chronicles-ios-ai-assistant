import Foundation
import WebKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The JavaScript bridge (docs/SMITH_REBUILD_PLAN.md, "The bridge"). The page
/// calls `window.webkit.messageHandlers.smith.postMessage({ id, method, params })`;
/// Smith answers with `window.__smithReply(id, { result } | { error })` and sends
/// events with `window.__smithEvent(name, payload)`.
final class Bridge: NSObject, WKScriptMessageHandler {
    static let handlerName = "smith"

    weak var webView: WKWebView?
    /// The client's current route changed (`nav.setRoute`).
    var onRouteChange: ((String) -> Void)?
    /// The page's theme ("light" / "dark", or "" before it has one) and accent colour changed
    /// (`shell.look`, from Smith's own `lookWatcherScript`).
    var onLookChange: ((String, String) -> Void)?
    /// The assistant's name and avatar picture changed (`nav.setAssistant`): the name, and the
    /// picture's path inside the bundled client, or nil for the standard drawn orb.
    var onAssistantChange: ((String, String?, String) -> Void)?
    /// What the assistant is doing ("idle", "listening" or "thinking") and whether listening is
    /// switched on, for the tab's avatar (`nav.setAssistant`).
    var onAssistantActivity: ((String, Bool) -> Void)?
    /// The journal is open, or not (`nav.setSignedIn`): the tab bar shows only while it is.
    var onSignedInChange: ((Bool) -> Void)?

    let services: BridgeServices
    /// Spoken replies, played natively (audio.play / audio.stop).
    private let audioPlayback = AudioPlayback()

    init(services: BridgeServices) {
        self.services = services
        super.init()
        services.sendEvent = { [weak self] name, payload in self?.sendEvent(name, payload: payload) }
    }

    /// What `window.smithNative.platform` says.
    static var platform: String {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad ? "ipados" : "ios"
        #else
        return "macos"
        #endif
    }

    /// What this build offers on a platform: only what works there.
    static func features(platform: String, healthAvailable: Bool, speechSupported: Bool) -> [String] {
        var features = ["biometric", "reminders"]
        if speechSupported { features.append("speech") }
        features += ["share", "links", "audio"]
        if platform == "ios" || platform == "ipados" {
            features.append("haptics")
            if healthAvailable { features.append("health") }
        }
        // The native tab bar is on iPhone and iPad (the Mac has Chronicles' own desktop layout)
        if platform == "ios" || platform == "ipados" { features.append("tabs") }
        return features
    }

    var features: [String] {
        Self.features(platform: Self.platform, healthAvailable: services.healthAvailable, speechSupported: services.speechSupported)
    }

    /// Injected at document start, in the main frame only.
    func injectionScript() -> String {
        let info: [String: Any] = ["platform": Self.platform, "version": ShellConfig.appVersion, "features": features]
        let json = (try? JSONSerialization.data(withJSONObject: info)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return """
        (() => {
          if (window.smithNative) return;
          const info = \(json);
          Object.freeze(info.features);
          Object.defineProperty(window, 'smithNative', { value: Object.freeze(info), writable: false, configurable: false });
        })();
        """
    }

    /// Debug builds launched with `-forwardConsole`: the page's errors and
    /// warnings go to stdout too.
    static let consoleForwardingScript = """
    (() => {
      const handler = window.webkit.messageHandlers.smith;
      let counter = 0;
      const send = (level, parts) => {
        const text = parts.map((part) => {
          if (part instanceof Error) return `${part.name}: ${part.message}`;
          if (typeof part === 'string') return part;
          try { return JSON.stringify(part); } catch { return String(part); }
        }).join(' ').slice(0, 2000);
        handler.postMessage({ id: `console-${++counter}`, method: 'diag.console', params: { level, text } });
      };
      for (const level of ['error', 'warn']) {
        const original = console[level].bind(console);
        console[level] = (...parts) => { send(level, parts); original(...parts); };
      }
      window.addEventListener('error', (event) => send('uncaught', [event.message, `${event.filename}:${event.lineno}`]));
      window.addEventListener('unhandledrejection', (event) => send('unhandledrejection', [event.reason]));
      document.addEventListener('securitypolicyviolation', (event) =>
        send('csp', [`${event.violatedDirective} blocked ${event.blockedURI || '(inline)'}`]));
    })();
    """

    /// Smith's own script (not part of the client's contract): tells the shell the page's
    /// theme (`html[data-theme]`) and accent (`--color-accent-text`, the shade Chronicles draws
    /// text in for that theme), so the native tab bar matches the page.
    static let lookWatcherScript = """
    (() => {
      const handler = window.webkit.messageHandlers.smith;
      let lastLook = '';
      let counter = 0;
      const report = () => {
        const root = document.documentElement;
        const theme = root.dataset.theme === 'light' || root.dataset.theme === 'dark' ? root.dataset.theme : '';
        const accent = getComputedStyle(root).getPropertyValue('--color-accent-text').trim();
        const look = `${theme}|${accent}`;
        if (look === lastLook) return;
        lastLook = look;
        handler.postMessage({ id: `look-${++counter}`, method: 'shell.look', params: { theme, accent } });
      };
      new MutationObserver(report).observe(document.documentElement, { attributes: true, attributeFilter: ['data-theme', 'style'] });
      report();
    })();
    """

    struct BridgeError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    // MARK: Receiving calls

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // Only the app's own page, in its main frame, may call Smith
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, origin.protocol == ShellConfig.scheme, origin.host == ShellConfig.host else {
            ShellLog.info("Bridge: refused a message from \(origin.protocol)://\(origin.host)")
            return
        }
        guard let body = message.body as? [String: Any],
              let id = body["id"] as? String,
              let method = body["method"] as? String else {
            ShellLog.info("Bridge: a message without id or method was ignored")
            return
        }
        let params = body["params"] as? [String: Any] ?? [:]
        #if DEBUG
        // The method's name only, never what was sent with it
        if method != "diag.console" { ShellLog.info("Bridge: \(method)") }
        #endif
        Task {
            do {
                let result = try await handle(method: method, params: params)
                reply(id: id, payload: ["result": result])
            } catch {
                reply(id: id, payload: ["error": error.localizedDescription])
            }
        }
    }

    /// Routes one call to its method. Internal so SmithTests can call it.
    func handle(method: String, params: [String: Any]) async throws -> Any {
        switch method {
        case "haptics.play":
            return playHaptic(style: params["style"] as? String ?? "light")
        case "share.open":
            return try openShareSheet(text: params["text"] as? String, url: params["url"] as? String)
        case "links.open":
            guard let text = params["url"] as? String, let url = URL(string: text) else {
                throw BridgeError(message: "links.open needs a url")
            }
            return ["opened": Self.openOutside(url)]
        case "nav.setRoute":
            guard let route = params["route"] as? String, route.hasPrefix("/") else {
                throw BridgeError(message: "nav.setRoute needs a route starting with /")
            }
            onRouteChange?(route)
            return ["route": route]
        case "nav.setAssistant":
            let name = (params["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // Only a picture inside the app's own assets: a plain path, no way out of the folder
            var art: String?
            if let path = params["art"] as? String {
                let segments = path.split(separator: "/")
                guard path.hasPrefix("/assets/"), !segments.contains(where: { $0 == "." || $0 == ".." }),
                      [".webp", ".png", ".jpg"].contains(where: { path.lowercased().hasSuffix($0) }) else {
                    throw BridgeError(message: "nav.setAssistant's art must be a picture under /assets/")
                }
                art = path
            }
            let look = (params["look"] as? String ?? "").filter { $0.isLetter || $0 == "_" }
            onAssistantChange?(name.isEmpty ? "Sam" : String(name.prefix(24)), art, String(look.prefix(40)))
            let state = params["state"] as? String ?? "idle"
            onAssistantActivity?(["listening", "thinking"].contains(state) ? state : "idle", params["listeningOn"] as? Bool ?? false)
            return ["noted": true]
        case "nav.setSignedIn":
            onSignedInChange?(params["signedIn"] as? Bool ?? false)
            return ["noted": true]
        case "shell.look":
            onLookChange?(params["theme"] as? String ?? "", params["accent"] as? String ?? "")
            return ["noted": true]
        case "diag.report" where ShellConfig.isSelfTest:
            return diagReport(params)
        case "diag.console" where ShellConfig.forwardsConsole:
            ShellLog.info("console.\(params["level"] as? String ?? "log"): \(params["text"] as? String ?? "")")
            return ["logged": true]

        // Face ID / Touch ID: the device secret Chronicles wraps its key with (never logged)
        case "biometric.status":
            return services.biometricStatus
        case "biometric.saveSecret":
            return ["secret": try await services.saveSecret()]
        case "biometric.readSecret":
            return ["secret": try await services.readSecret()]
        case "biometric.clear":
            services.clearSecret()
            return ["cleared": true]

        // Apple Health (iPhone and iPad; the Mac answers available: false)
        case "health.status":
            return await services.healthStatus()
        case "health.authorize":
            return try await services.healthAuthorize()
        case "health.readDays":
            guard let from = params["from"] as? String, let to = params["to"] as? String else {
                throw BridgeError(message: "health.readDays needs from and to (yyyy-mm-dd)")
            }
            return try await services.healthReadDays(from: from, to: to)

        // Reminders as local notifications
        case "reminders.permission":
            return await services.reminderPermission()
        case "reminders.requestPermission":
            return await services.requestReminderPermission()
        case "reminders.replaceAll":
            guard let rawItems = params["items"] as? [Any] else {
                throw BridgeError(message: "reminders.replaceAll needs items (an empty list clears them)")
            }
            let reminders = rawItems.compactMap { ($0 as? [String: Any]).flatMap(NativeReminder.init(bridgeValue:)) }
            return await services.replaceReminders(reminders)

        // On-device speech to text; words arrive as speech.partial / speech.final events
        case "speech.start":
            guard services.speechSupported else {
                throw BridgeError(message: "On-device speech recognition isn't available on this device.")
            }
            // The self-test never brings up the permission prompts (unless asked with -selftestMic)
            try await services.startSpeech(mayAskPermission: !ShellConfig.isSelfTest || ShellConfig.selfTestUsesMicrophone)
            return ["listening": true]
        case "speech.stop":
            return ["stopped": true, "text": services.stopSpeech()]
        // A spoken reply's audio (MP3, base64), played natively to its end
        case "audio.play":
            guard let encoded = params["data"] as? String, let audio = Data(base64Encoded: encoded), !audio.isEmpty,
                  audio.count <= 8_000_000 else {
                throw BridgeError(message: "audio.play needs data: the audio as base64 (up to 8 MB)")
            }
            try await audioPlayback.play(audio)
            return ["played": true]
        case "audio.stop":
            audioPlayback.stop()
            return ["stopped": true]
        default:
            throw BridgeError(message: "Unknown method \(method)")
        }
    }

    // MARK: Replies and events

    private func reply(id: String, payload: [String: Any]) {
        webView?.callAsyncJavaScript(
            "if (window.__smithReply) window.__smithReply(id, reply);",
            arguments: ["id": id, "reply": payload], in: nil, in: .page) { result in
                if case .failure(let error) = result { ShellLog.info("Bridge: reply \(id) failed: \(error.localizedDescription)") }
            }
    }

    /// Sends an event; `delivered` says whether the page had a receiver installed.
    func sendEvent(_ name: String, payload: [String: Any] = [:], delivered: ((Bool) -> Void)? = nil) {
        guard let webView else { delivered?(false); return }
        webView.callAsyncJavaScript(
            "if (!window.__smithEvent) return false; window.__smithEvent(name, payload); return true;",
            arguments: ["name": name, "payload": payload], in: nil, in: .page) { result in
                switch result {
                case .success(let value): delivered?((value as? Bool) ?? false)
                case .failure: delivered?(false)
                }
            }
    }

    // MARK: Methods

    private func playHaptic(style: String) -> [String: Any] {
        #if os(iOS)
        switch style {
        case "success": UINotificationFeedbackGenerator().notificationOccurred(.success)
        case "warning": UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case "medium": UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        default: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        return ["played": true]
        #else
        return ["played": false]
        #endif
    }

    private func openShareSheet(text: String?, url: String?) throws -> [String: Any] {
        var items: [Any] = []
        if let text, !text.isEmpty { items.append(text) }
        if let url, let link = URL(string: url), ["http", "https"].contains(link.scheme?.lowercased() ?? "") {
            items.append(link)
        }
        guard !items.isEmpty else { throw BridgeError(message: "share.open needs text or an http(s) url") }
        guard let webView else { throw BridgeError(message: "Nothing to share from") }
        #if os(iOS)
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = webView
        sheet.popoverPresentationController?.sourceRect = CGRect(x: webView.bounds.midX, y: webView.bounds.midY, width: 1, height: 1)
        guard let presenter = Self.topViewController(from: webView.window?.rootViewController) else {
            throw BridgeError(message: "Nothing to show the share sheet from")
        }
        presenter.present(sheet, animated: true)
        #else
        let picker = NSSharingServicePicker(items: items)
        let anchor = NSRect(x: webView.bounds.midX, y: webView.bounds.midY, width: 1, height: 1)
        picker.show(relativeTo: anchor, of: webView, preferredEdge: .minY)
        #endif
        return ["shown": true]
    }

    #if os(iOS)
    static func topViewController(from root: UIViewController?) -> UIViewController? {
        var top = root
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
    #endif

    /// Opens a link outside the app (Safari or the default browser, Mail, Phone).
    @discardableResult
    static func openOutside(_ url: URL) -> Bool {
        guard ["http", "https", "mailto", "tel"].contains(url.scheme?.lowercased() ?? "") else {
            ShellLog.info("Bridge: refused to open a \(url.scheme ?? "schemeless") link outside")
            return false
        }
        #if os(iOS)
        UIApplication.shared.open(url)
        #else
        NSWorkspace.shared.open(url)
        #endif
        return true
    }

    private func diagReport(_ params: [String: Any]) -> [String: Any] {
        let name = params["name"] as? String ?? "?"
        let status = params["status"] as? String ?? "info"
        let detail = params["detail"] as? String ?? ""
        ShellLog.selfTest("\(status.uppercased()) \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        if name == "done" && ShellConfig.selfTestExits {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                fflush(stdout)
                exit(0)
            }
        }
        return ["logged": true]
    }
}
