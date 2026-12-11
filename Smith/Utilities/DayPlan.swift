import Foundation
import SmithCore

/// One thing in today's plan: a calendar event or a task, with its time if it has one.
struct PlanItem: Identifiable, Equatable {
    let id: String
    let title: String
    /// "HH:MM"
    let start: String?
    let end: String?
    /// Set when it is a task (so it can be ticked); nil for a calendar event.
    let task: PlanTask?

    var isTask: Bool { task != nil }

    /// "9:55 AM – 10:55 AM", "9:55 AM" or "Anytime".
    var timeText: String {
        guard let start else { return "Anytime" }
        guard let end else { return DayPlan.clock(start) }
        return "\(DayPlan.clock(start)) – \(DayPlan.clock(end))"
    }
}

enum DayPlan {
    /// Today's events and tasks, the timed ones first in order, then the rest. A task that is
    /// both due today and overdue appears once.
    static func items(_ overview: DayOverview) -> [PlanItem] {
        var seen = Set<String>()
        let tasks = (overview.tasksToday + overview.overdue).filter { seen.insert($0.id).inserted }
        let events = overview.events.filter { !$0.allDay }.enumerated().map { index, event in
            PlanItem(id: "event-\(index)", title: event.title, start: event.time, end: event.endTime, task: nil)
        }
        let taskItems = tasks.map { task in
            PlanItem(id: "task-\(task.id)", title: task.title, start: task.scheduledTime.map { String($0.prefix(5)) }, end: nil, task: task)
        }
        let all = events + taskItems
        return all.filter { $0.start != nil }.sorted { ($0.start ?? "") < ($1.start ?? "") } + all.filter { $0.start == nil }
    }

    /// The item under way at `now` ("HH:MM"): started, and not yet ended (an item with no end counts for an hour).
    static func current(in items: [PlanItem], now: String = nowText()) -> PlanItem? {
        items.last { item in
            guard let start = item.start, start <= now else { return false }
            let end = item.end ?? Self.adding(minutes: 60, to: start)
            return now < end
        }
    }

    static func nowText(_ date: Date = Date()) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func adding(minutes: Int, to time: String) -> String {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return time }
        let total = min(23 * 60 + 59, parts[0] * 60 + parts[1] + minutes)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// "13:05" as "1:05 PM" (or as the device writes the time).
    static func clock(_ time: String) -> String {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2, let date = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date()) else { return time }
        return date.formatted(date: .omitted, time: .shortened)
    }
}
