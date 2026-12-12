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

    /// At launch: recording follows the switch, and changes are saved (a moment after the
    /// last one, off the main actor: a reply's several requests seal the list once).
    static func start() {
        RequestLog.shared.isEnabled = isOn
        RequestLog.shared.onChange = { exchanges in saver.save(exchanges) }
    }

    /// Unlocked: what was recorded before comes back, and recording can start.
    static func open() {
        RequestLog.shared.load(EncryptedFile.read([LoggedExchange].self, file) ?? [])
        RequestLog.shared.isOpen = true
    }

    /// Locked: nothing recorded stays in memory (the file stays, sealed).
    /// A request still finishing after the lock is not recorded either.
    static func close() {
        RequestLog.shared.isOpen = false
        // A save still waiting goes now: sealed if the key is still here, otherwise dropped
        // (never kept to be written after the next unlock)
        saver.flush()
        RequestLog.shared.clear(notify: false)
    }

    /// Clear in Settings (while unlocked, so the empty list is saved over the old one).
    static func clear() { RequestLog.shared.clear(notify: true) }

    static func erase() {
        isOn = false
        RequestLog.shared.clear(notify: false)
        saver.discard()
        EncryptedFile.delete(file)
    }

    private static let saver = DebouncedSaver(file: file)
}

/// Saves the request log a moment after it last changed, on a queue of its own: only the
/// latest list is sealed, once, however many exchanges were recorded meanwhile.
nonisolated final class DebouncedSaver: @unchecked Sendable {
    /// How long after the last change the list is saved.
    static let delay: DispatchTimeInterval = .milliseconds(800)

    private let file: String
    /// User-initiated, not lower: `flush` and `discard` wait on it from the main thread, and the
    /// main thread waiting on lower-priority work is a hang risk.
    private let queue = DispatchQueue(label: "smith.request-log.save", qos: .userInitiated)
    private let lock = NSLock()
    private var pending: [LoggedExchange]?
    private var scheduled = false

    init(file: String) { self.file = file }

    func save(_ exchanges: [LoggedExchange]) {
        let needsSchedule: Bool = lock.withLock {
            pending = exchanges
            defer { scheduled = true }
            return !scheduled
        }
        if needsSchedule { queue.asyncAfter(deadline: .now() + Self.delay) { [self] in write() } }
    }

    /// Saves what is waiting now, and waits until it is saved.
    func flush() { queue.sync { write() } }

    /// Forgets what is waiting (the file is being deleted), and waits for a save under way.
    func discard() {
        lock.withLock { pending = nil }
        queue.sync {}
    }

    private func write() {
        let exchanges: [LoggedExchange]? = lock.withLock {
            defer { pending = nil; scheduled = false }
            return pending
        }
        if let exchanges { _ = EncryptedFile.write(exchanges, file) }
    }
}
