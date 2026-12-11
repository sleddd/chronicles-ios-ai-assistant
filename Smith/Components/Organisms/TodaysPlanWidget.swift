import SwiftUI

/// One later stop on Today's Plan: when it is, and what it is.
struct PlanStop: Identifiable, Equatable {
    let id: String
    let time: String
    let title: String
    /// Set when it is a task, which opens to view and change; nil for an event.
    var taskID: String? = nil
}

/// Today's Plan on Home: the title over a divider, then a timeline of what is happening now
/// (with its buttons) and what comes next, and a link that opens the rest of the day in place.
/// Sizes and spacing are measured from the design.
struct TodaysPlanWidget: View {
    /// The first item of the plan, always drawn as the highlighted card: what is under way now,
    /// or else what comes next.
    var leadTitle: String?
    /// The label above it: "NOW • 12:35 PM", or "NEXT • 2:25 PM" when nothing is under way.
    var leadLabel: String
    /// The first item's task, when it is one (it opens when its title is tapped).
    var leadTaskID: String? = nil
    /// When the running focus session ends (nil: none running).
    var focusEndsAt: Date?
    /// The next few items, shown below the highlighted card.
    var upcoming: [PlanStop]
    /// Every item of the day but the highlighted one, in order, shown when the list is opened.
    var everyOtherItem: [PlanStop]
    /// How many items the whole day has (0: nothing planned).
    var totalCount: Int
    var onStartFocus: () -> Void = {}
    var onStopFocus: () -> Void = {}
    /// Nil when the first item can't be ticked.
    var onMarkDone: (() -> Void)?
    /// Opens a task to view and change it.
    var onOpenTask: (String) -> Void = { _ in }
    /// Opens the sheet to add a task for today.
    var onAddTask: () -> Void = {}
    @State private var showsWholeDay = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(title: "Today’s Plan") { CalendarOutlineIcon(color: Theme.planAccent) } trailing: {
                Button(action: onAddTask) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus").font(.system(size: 16, weight: .regular))
                        SmithText("Add task", .widgetNote, color: Theme.planAccent)
                    }
                    .foregroundStyle(Theme.planAccent).contentShape(Rectangle())
                }
                .buttonStyle(.tap)
            }
                .padding(.bottom, Metrics.dividerToTimeline)
            if totalCount == 0 { SmithText("Nothing planned for today.", .detail) }
            TimelineList {
                if let leadTitle {
                    TimelineCard(insets: Metrics.currentCardInsets) {
                        // The time tracker in the card's top-right corner, for a task
                        HStack(alignment: .center) {
                            nowLabel
                            Spacer(minLength: 8)
                            if let leadTaskID { StopwatchButton(taskID: leadTaskID).padding(.vertical, -8) }
                        }
                        opens(leadTaskID) { SmithText(leadTitle, .timelineHeadline).lineSpacing(Metrics.headlineLineSpacing).fixedSize(horizontal: false, vertical: true) }.padding(.top, Metrics.nowToTitle)
                        HStack(spacing: Metrics.betweenButtons) {
                            if focusEndsAt != nil {
                                PlanPillButton(title: "Stop focus", isFilled: true, action: onStopFocus)
                            } else {
                                PlanPillButton(title: "Start focus", isFilled: true, action: onStartFocus)
                            }
                            if let onMarkDone { PlanPillButton(title: "Mark done", isFilled: false, action: onMarkDone) }
                        }
                        .padding(.top, Metrics.titleToButtons)
                    }
                }
                ForEach(showsWholeDay ? everyOtherItem : upcoming) { stop in
                    TimelineCard(insets: Metrics.upcomingInsets, isPlain: true) {
                        HStack(alignment: .top, spacing: 8) {
                            opens(stop.taskID) {
                                VStack(alignment: .leading, spacing: 0) {
                                    SmithText(stop.time, .timelineTime)
                                    SmithText(stop.title, .timelineText).lineSpacing(4).fixedSize(horizontal: false, vertical: true).padding(.top, Metrics.timeToTitle)
                                }
                            }
                            // The time tracker at the right, for a task
                            if let taskID = stop.taskID { StopwatchButton(taskID: taskID).padding(.top, -6) }
                        }
                    }
                }
            }
            if everyOtherItem.count > upcoming.count {
                Button { withAnimation(.easeInOut(duration: 0.25)) { showsWholeDay.toggle() } } label: {
                    SmithText(showsWholeDay ? "Show fewer" : "See all \(totalCount)", .timelineLink)
                }
                    .buttonStyle(.tap)
                    .padding(.top, Metrics.timelineToLink)
            }
        }
    }

    /// A task's words, tappable to open it; an event's, as they are.
    @ViewBuilder private func opens<Label: View>(_ taskID: String?, @ViewBuilder label: () -> Label) -> some View {
        if let taskID {
            Button { onOpenTask(taskID) } label: { label().frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                .buttonStyle(.tap)
                .accessibilityHint("Opens the task")
        } else {
            label()
        }
    }

    @ViewBuilder private var nowLabel: some View {
        if let focusEndsAt {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let secondsLeft = max(0, Int(focusEndsAt.timeIntervalSince(context.date)))
                SmithText(String(format: "FOCUSING • %d:%02d LEFT", secondsLeft / 60, secondsLeft % 60), .timelineNow)
            }
        } else {
            SmithText(leadLabel.uppercased(), .timelineNow)
        }
    }

    /// The widget's spacing, in points.
    enum Metrics {
        static let dividerToTimeline: CGFloat = 23
        static let currentCardInsets = EdgeInsets(top: 13.5, leading: 25, bottom: 24, trailing: 25)
        /// The later stops have no card: their words sit beside the dot, the time level with it.
        static let upcomingInsets = EdgeInsets(top: 12, leading: 0, bottom: 4, trailing: 0)
        /// The highlighted title's lines 1.4 times its size apart (Work Sans Light sets them 1.22 apart on
        /// its own), worked out from the size it is shown at, so it holds with larger text too.
        static var headlineLineSpacing: CGFloat { Theme.scaled(headlineSize) * (1.4 - 1.22) }
        static let headlineSize: CGFloat = 19
        static let nowToTitle: CGFloat = 10
        static let titleToButtons: CGFloat = 28
        static let betweenButtons: CGFloat = 16
        static let timeToTitle: CGFloat = 2.5
        static let timelineToLink: CGFloat = 26
    }
}

/// A pill button on Today's Plan: filled lavender, or outlined.
struct PlanPillButton: View {
    let title: String
    var isFilled: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            SmithText(title, .timelineAction, color: isFilled ? Theme.planButtonText : Theme.planText)
                .padding(.horizontal, 30).frame(height: 38)
                .background(isFilled ? Theme.planAccent : Color.clear, in: Capsule())
                .overlay(Capsule().stroke(isFilled ? Theme.planAccent : Theme.planButtonOutline, lineWidth: 1))
        }
        .buttonStyle(.tap)
    }
}
