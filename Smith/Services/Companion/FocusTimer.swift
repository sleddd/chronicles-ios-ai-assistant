import Foundation
import Observation

/// A focus session: a countdown for the block under way, kept on this device. The minutes
/// done today add up on Home ("0/9 · 25 min"). Nothing is sent anywhere.
@MainActor @Observable
final class FocusTimer {
    /// The usual length of a session.
    static let sessionMinutes = 25

    private(set) var startedAt: Date?
    private(set) var label = ""
    /// How long the running session is, in minutes.
    private(set) var minutes = FocusTimer.sessionMinutes
    private var finishTask: Task<Void, Never>?

    var isRunning: Bool { startedAt != nil }

    /// When the running session ends.
    var endsAt: Date? { startedAt?.addingTimeInterval(TimeInterval(minutes * 60)) }

    /// Minutes focused today, finished sessions only.
    var minutesToday: Int { UserDefaults.standard.integer(forKey: Self.key()) }

    func start(for label: String, minutes: Int = FocusTimer.sessionMinutes) {
        guard !isRunning else { return }
        startedAt = Date(); self.label = label; self.minutes = max(1, minutes)
        finishTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, minutes) * 60))
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    /// Ends the session and adds the whole minutes done (up to the session's length).
    func stop() {
        guard let startedAt else { return }
        finishTask?.cancel(); finishTask = nil
        let minutesDone = min(minutes, Int(Date().timeIntervalSince(startedAt) / 60))
        UserDefaults.standard.set(minutesToday + minutesDone, forKey: Self.key())
        self.startedAt = nil; label = ""
    }

    private static func key(_ date: Date = Date()) -> String {
        "focusMinutes-" + date.formatted(.iso8601.year().month().day())
    }
}
