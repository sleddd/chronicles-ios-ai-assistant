import SwiftUI

/// The time tracker on a task: a small stopwatch in the accent. Tap to start timing; while it runs
/// it shows the time so far (filled); tap again to stop. With time already tracked today it
/// shows that total beside it.
struct StopwatchButton: View {
    let taskID: String
    @Environment(AppModel.self) private var app

    var body: some View {
        let stopwatch = app.stopwatch
        let isRunning = stopwatch.isRunning(taskID)
        Button { stopwatch.toggle(taskID) } label: {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = stopwatch.seconds(taskID, now: context.date)
                HStack(spacing: 5) {
                    if seconds > 0 { Text(verbatim: Self.clock(seconds)).font(Theme.openSans(13, .medium)).monospacedDigit() }
                    Image(systemName: isRunning ? "stopwatch.fill" : "stopwatch").font(.system(size: 17, weight: .regular))
                }
                .foregroundStyle(isRunning ? Theme.planAccent : Theme.planAccent.opacity(0.85))
                .padding(.horizontal, 6).frame(minWidth: 32, minHeight: 32).contentShape(Rectangle())
            }
        }
        .buttonStyle(.tap)
        .accessibilityLabel(isRunning ? "Stop timing this task" : "Time this task")
    }

    /// "4:05", or "1:04:05" past an hour.
    static func clock(_ seconds: Int) -> String {
        let hours = seconds / 3600, minutes = (seconds % 3600) / 60, rest = seconds % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}
