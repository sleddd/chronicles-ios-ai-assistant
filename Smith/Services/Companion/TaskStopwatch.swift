import Foundation
import SmithCore

/// The stopwatch on a task (Today's Plan, Today's agenda): time spent on it, one task at a time.
/// Kept on this device, by day; Chronicles doesn't let Smith write its own time log.
@Observable
final class TaskStopwatch {
    /// The task being timed and since when, or nil.
    private(set) var runningTaskID: String?
    private(set) var startedAt: Date?

    /// Starts timing a task, stopping (and keeping the time of) any other first.
    func start(_ taskID: String) {
        if runningTaskID != nil { stop() }
        runningTaskID = taskID; startedAt = Date()
    }

    /// Stops the stopwatch and adds the time to the task's total for today.
    func stop() {
        guard let taskID = runningTaskID, let startedAt else { return }
        let seconds = Int(Date().timeIntervalSince(startedAt))
        UserDefaults.standard.set(savedSeconds(taskID) + seconds, forKey: Self.key(taskID))
        runningTaskID = nil; self.startedAt = nil
        DayKeyedDefaults.prune(prefix: Self.keyPrefix)
    }

    func toggle(_ taskID: String) { runningTaskID == taskID ? stop() : start(taskID) }

    func isRunning(_ taskID: String) -> Bool { runningTaskID == taskID }

    /// Seconds timed on a task today, with the running stretch up to `now`.
    func seconds(_ taskID: String, now: Date = Date()) -> Int {
        savedSeconds(taskID) + (runningTaskID == taskID ? Int(now.timeIntervalSince(startedAt ?? now)) : 0)
    }

    private func savedSeconds(_ taskID: String) -> Int { UserDefaults.standard.integer(forKey: Self.key(taskID)) }

    private static let keyPrefix = "taskSeconds-"

    /// The day in their own time zone (an ISO date would be the day in Greenwich).
    private static func key(_ taskID: String, on date: Date = Date()) -> String {
        keyPrefix + Day.key(for: date) + "-" + taskID
    }
}
