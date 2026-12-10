import SwiftUI
import SmithCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Whether Smith is on screen: in front on the iPad, or with a window showing on the Mac.
/// The moving background and the orb rest when it isn't, and on the iPad the screen is
/// covered (the app switcher keeps a picture of it).
@MainActor @Observable
final class SceneActivity {
    static let shared = SceneActivity()
    private(set) var isVisible = true

    private init() {
        let center = NotificationCenter.default
        #if os(macOS)
        center.addObserver(forName: NSApplication.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isVisible = NSApp.occlusionState.contains(.visible) }
        }
        #else
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isVisible = false }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isVisible = true }
        }
        #endif
    }
}
