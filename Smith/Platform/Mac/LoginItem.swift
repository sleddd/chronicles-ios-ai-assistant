#if os(macOS)
import SwiftUI
import ServiceManagement
import SmithCore

/// Start at login, as a menu bar companion.
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ enabled: Bool) {
        do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch {}
    }
}

#endif
