#if os(macOS)
import SwiftUI
import ServiceManagement
import SmithCore

/// Start at login, as a menu bar companion.
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Why the last change didn't take (for Settings to show); nil when it did.
    @MainActor static private(set) var problem: String?

    /// Turns start-at-login on or off. Returns why it couldn't, or nil when it worked.
    /// Turned on but waiting for approval in System Settings → General → Login Items: said so.
    @MainActor @discardableResult
    static func set(_ enabled: Bool) -> String? {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            problem = SMAppService.mainApp.status == .requiresApproval
                ? "Smith is waiting for your approval in System Settings → General → Login Items." : nil
        } catch {
            problem = enabled ? "Smith couldn’t be set to start at login: \(error.localizedDescription)"
                : "Smith couldn’t be taken out of the login items: \(error.localizedDescription)"
        }
        return problem
    }
}

#endif
