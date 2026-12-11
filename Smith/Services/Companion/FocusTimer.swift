import Foundation
import Observation
import SmithCore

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
        DayKeyedDefaults.prune(prefix: Self.keyPrefix)
    }

    private static let keyPrefix = "focusMinutes-"

    /// The day in their own time zone (an ISO date would be the day in Greenwich).
    private static func key(_ date: Date = Date()) -> String { keyPrefix + Day.key(for: date) }
}

/// Counts kept in UserDefaults by day ("focusMinutes-2026-12-10", "taskSeconds-2026-12-10-…"):
/// the older ones go, so the defaults don't fill up with days nobody looks at again.
enum DayKeyedDefaults {
    /// How many days of counts are kept.
    static let daysKept = 14

    /// Removes every key that starts with `prefix` and a day more than `daysKept` days ago.
    static func prune(prefix: String, now: Date = Date(), defaults: UserDefaults = .standard) {
        guard let cutoffDate = Calendar.current.date(byAdding: .day, value: -daysKept, to: now) else { return }
        let cutoff = Day.key(for: cutoffDate)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            // Day keys sort as text: "2026-11-25" < "2026-12-10"
            let day = String(key.dropFirst(prefix.count).prefix(10))
            if day.count == 10, day < cutoff { defaults.removeObject(forKey: key) }
        }
    }
}
