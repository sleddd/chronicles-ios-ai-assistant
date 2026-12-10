import Foundation
import SmithCore

/// The request log on this device (Settings → Request log). Switched on per device,
/// off until chosen. What it records holds journal text, so it is a personal file:
/// sealed under the vault key, readable only while Smith is unlocked, never synced.
nonisolated enum RequestLogStore {
    static let file = "request-log.smith"
    private static let onKey = "requestLogOn"

    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: onKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: onKey)
            RequestLog.shared.isEnabled = newValue
        }
    }

    /// At launch: recording follows the switch, and every change is saved.
    static func start() {
        RequestLog.shared.isEnabled = isOn
        RequestLog.shared.onChange = { exchanges in EncryptedFile.write(exchanges, file) }
    }

    /// Unlocked: what was recorded before comes back.
    static func open() {
        RequestLog.shared.isOpen = true
        RequestLog.shared.load(EncryptedFile.read([LoggedExchange].self, file) ?? [])
    }

    /// Locked: nothing recorded stays in memory (the file stays, sealed).
    /// A request still finishing after the lock is not recorded either.
    static func close() {
        RequestLog.shared.isOpen = false
        RequestLog.shared.clear(notify: false)
    }

    /// Clear in Settings (while unlocked, so the empty list is saved over the old one).
    static func clear() { RequestLog.shared.clear(notify: true) }

    static func erase() {
        isOn = false
        RequestLog.shared.clear(notify: false)
        EncryptedFile.delete(file)
    }
}
