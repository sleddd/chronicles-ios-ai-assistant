import Foundation

/// The native features the bridge offers, behind one protocol so the bridge's routing can be
/// tested with a stand-in (SmithTests). `NativeServices` is the real one.
@MainActor
protocol BridgeServices: AnyObject {
    /// Sends a bridge event; set by the bridge.
    var sendEvent: ((String, [String: Any]) -> Void)? { get set }

    var biometricStatus: [String: Any] { get }
    /// A new 32-byte secret behind biometrics, base64.
    func saveSecret() async throws -> String
    /// The secret, after Face ID / Touch ID, base64.
    func readSecret() async throws -> String
    func clearSecret()

    var healthAvailable: Bool { get }
    func healthStatus() async -> [String: Any]
    func healthAuthorize() async throws -> [String: Any]
    func healthReadDays(from: String, to: String) async throws -> [[String: Any]]

    func reminderPermission() async -> String
    /// Asks iOS for notification permission: only from the person's own tap (Settings → Allow).
    func requestReminderPermission() async -> String
    func replaceReminders(_ reminders: [NativeReminder]) async -> [String: Any]

    var speechSupported: Bool { get }
    func startSpeech(mayAskPermission: Bool) async throws
    func stopSpeech() -> String
}

/// The real native features: Face ID / Touch ID, Apple Health, reminders and speech.
@MainActor
final class NativeServices: BridgeServices {
    var sendEvent: ((String, [String: Any]) -> Void)? {
        didSet { speech.sendEvent = sendEvent }
    }

    private let health = HealthReader()
    private let reminders = ReminderScheduler()
    private let speech = SpeechListener()

    init() {
        reminders.start()
        health.onChange = { [weak self] in self?.sendEvent?("health.changed", [:]) }
    }

    // MARK: Face ID / Touch ID

    var biometricStatus: [String: Any] { DeviceSecret.status().bridgeValue }

    func saveSecret() async throws -> String {
        // The Keychain can block: off the main thread
        try await Task.detached { try DeviceSecret.save().base64EncodedString() }.value
    }

    func readSecret() async throws -> String {
        // Blocks while Face ID / Touch ID shows
        try await Task.detached { try DeviceSecret.read().base64EncodedString() }.value
    }

    func clearSecret() { DeviceSecret.clear() }

    // MARK: Apple Health

    var healthAvailable: Bool { health.isAvailable }

    func healthStatus() async -> [String: Any] { await health.status().bridgeValue }

    func healthAuthorize() async throws -> [String: Any] { try await health.authorize().bridgeValue }

    func healthReadDays(from: String, to: String) async throws -> [[String: Any]] {
        try await health.readDays(from: from, to: to).map(\.bridgeValue)
    }

    // MARK: Reminders

    func reminderPermission() async -> String { await reminders.permission() }
    func requestReminderPermission() async -> String { await reminders.askPermission() }

    func replaceReminders(_ items: [NativeReminder]) async -> [String: Any] {
        let outcome = await reminders.replaceAll(items)
        return ["scheduled": outcome.scheduled, "permission": outcome.permission]
    }

    // MARK: Speech

    var speechSupported: Bool { speech.isSupported }

    func startSpeech(mayAskPermission: Bool) async throws { try await speech.start(mayAskPermission: mayAskPermission) }

    func stopSpeech() -> String { speech.stop() }
}
