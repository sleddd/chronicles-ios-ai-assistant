#if os(iOS)
import SwiftUI
import UIKit

/// The app's one screen on iPhone and iPad: the web view, and on iPhone the native tab bar
/// under it (never over it). The web view is a plain subview here, outside any SwiftUI view.
final class ShellViewController: UIViewController {
    private let shell: WebShell

    init(shell: WebShell) {
        self.shell = shell
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("ShellViewController is made in code") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(named: "LaunchBackground") ?? .systemBackground

        let webView = shell.webView
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        // Under the status bar: the client pads with env(safe-area-inset-top)
        var constraints = [
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.topAnchor),
        ]

        if UIDevice.current.userInterfaceIdiom == .phone {
            let tabBar = UIHostingController(rootView: PhoneTabBarHost(shell: shell))
            // The bar stays where it is when the keyboard comes up (the keyboard covers it)
            tabBar.safeAreaRegions = .container
            tabBar.view.backgroundColor = .clear
            tabBar.view.translatesAutoresizingMaskIntoConstraints = false
            addChild(tabBar)
            view.addSubview(tabBar.view)
            tabBar.didMove(toParent: self)
            constraints += [
                tabBar.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                tabBar.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                // Down to the screen's edge: the bar's colour fills the home indicator's strip
                tabBar.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                tabBar.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -PhoneTabBar.height),
                webView.bottomAnchor.constraint(equalTo: tabBar.view.topAnchor),
            ]
        } else {
            // iPad: Chronicles' own layout, edge to edge
            constraints.append(webView.bottomAnchor.constraint(equalTo: view.bottomAnchor))
        }
        NSLayoutConstraint.activate(constraints)
    }
}

/// The tab bar with what the shell knows: the route, the page's accent and theme, and the
/// assistant's name and avatar. The page's theme, never forced on the window: the page's own
/// "follow the system" setting must keep seeing the system's.
private struct PhoneTabBarHost: View {
    let shell: WebShell
    @Environment(\.colorScheme) private var systemColorScheme

    var body: some View {
        PhoneTabBar(currentRoute: shell.currentRoute, accent: shell.pageAccent,
                    assistantName: shell.assistantName, assistantArt: shell.assistantArt,
                    assistantLook: shell.assistantLook) { shell.go(to: $0) }
            .frame(height: PhoneTabBar.height)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Color("TabBackground"))
            .environment(\.colorScheme, shell.pageColorScheme ?? systemColorScheme)
    }
}
#endif
