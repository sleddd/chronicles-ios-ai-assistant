import SwiftUI
#if os(iOS)
import UIKit
#endif

// iPhone and iPad run on UIKit's own app and scene delegates, with the web view in a plain view
// controller. Hosted inside SwiftUI (a WindowGroup with the web view as a representable), the app
// crashed in UIKit on the second tap after typing in a field
// (`-[UIGestureRecognizer _delayTouchesForEvent:inPhase:]`, "object cannot be nil", 19 Dec 2026;
// SmithUITests/SignInTapTests reproduces it). The Mac keeps the SwiftUI app.

#if os(iOS)
@main
final class SmithAppDelegate: UIResponder, UIApplicationDelegate {
    /// The one web view and its bridge, for the app's whole life.
    static let shell = WebShell()
    private var shellWindow: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Line by line, so the self-test's output reaches a pipe as it happens
        setvbuf(stdout, nil, _IOLBF, 0)
        // The window is made here, when the scene connects, not by a scene delegate: iOS keeps
        // the scene's delegate class from the last install (the SwiftUI app's, on a device that
        // had the earlier build), and would never call a new delegate there
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sceneWillConnect(_:)), name: UIScene.willConnectNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneDidActivate(_:)), name: UIScene.didActivateNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneDidEnterBackground(_:)), name: UIScene.didEnterBackgroundNotification, object: nil)
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        UISceneConfiguration(name: "Smith", sessionRole: connectingSceneSession.role)
    }

    @objc private func sceneWillConnect(_ notification: Notification) {
        guard shellWindow == nil, let windowScene = notification.object as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = ShellViewController(shell: Self.shell)
        window.makeKeyAndVisible()
        shellWindow = window
    }

    @objc private func sceneDidActivate(_ notification: Notification) { Self.shell.appCameToForeground() }
    @objc private func sceneDidEnterBackground(_ notification: Notification) { Self.shell.appWentToBackground() }
}
#else
@main
struct SmithApp: App {
    @State private var shell = WebShell()

    init() {
        // Line by line, so the self-test's output reaches a pipe as it happens
        setvbuf(stdout, nil, _IOLBF, 0)
    }

    var body: some Scene {
        WindowGroup {
            MacShellView(shell: shell)
        }
        .defaultSize(width: 1280, height: 860)
    }
}

/// The Mac window: the web view, with Chronicles' own desktop layout.
struct MacShellView: View {
    let shell: WebShell
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        WebViewContainer(webView: shell.webView)
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active: shell.appCameToForeground()
                case .background: shell.appWentToBackground()
                default: break
                }
            }
    }
}
#endif
