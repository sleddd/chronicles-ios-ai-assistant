import Foundation
import Testing
@testable import SmithCore

/// Planning's rules come out as Chronicles has them: progress, deadlines, the roadmap's timeline
/// and the planner's weeks, and the export gives the fields the Planning screen reads.
struct PlanningTests {
    private func task(_ id: String, _ status: PlanTask.Status = .todo, goal: String? = nil, milestone: String? = nil,
                      scheduled: String? = nil, deadline: String? = nil, priority: String = "none") -> PlanTask {
        PlanTask(id: id, title: "Task \(id)", status: status, scheduledDate: scheduled, scheduledTime: nil, scheduledPart: nil,
                 deadline: deadline, deadlineTime: nil, priority: priority, goalID: goal, milestoneID: milestone,
                 openChecklistItems: 0, createdDay: nil)
    }
    private let isDone: (PlanTask) -> Bool = { $0.status == .done }

    @Test func aMilestoneCountsItsTasksAndLeavesIdeasOut() throws {
        let milestone = Milestone(id: "m", title: "M", status: "in_progress", goalID: "g", startOn: nil, targetDate: nil)
        let tasks = [task("1", .done, milestone: "m"), task("2", milestone: "m"), task("3", .backlog, milestone: "m")]
        let progress = try #require(Planning.milestoneProgress(milestone, tasks: tasks, isDone: isDone))
        #expect(progress == Planning.Progress(done: 1, total: 2, percent: 50))
    }

    @Test func aClosedMilestoneIsDoneInFull() throws {
        let milestone = Milestone(id: "m", title: "M", status: "completed", goalID: "g", startOn: nil, targetDate: nil)
        #expect(Planning.milestoneProgress(milestone, tasks: [task("1", milestone: "m"), task("2", milestone: "m")], isDone: isDone)?.percent == 100)
        #expect(Planning.milestoneProgress(milestone, tasks: [], isDone: isDone)?.percent == 100)
    }

    @Test func aGoalCountsDirectTasksMilestonesAndSkipsPausedOnes() {
        let goal = Goal(id: "g", title: "G", status: "in_progress", longTerm: false, category: "Career", startOn: nil, targetDate: nil)
        let milestones = [
            Milestone(id: "a", title: "A", status: "in_progress", goalID: "g", startOn: nil, targetDate: nil),
            Milestone(id: "b", title: "B", status: "completed", goalID: "g", startOn: nil, targetDate: nil),   // no tasks: one piece of work, done
            Milestone(id: "c", title: "C", status: "paused", goalID: "g", startOn: nil, targetDate: nil),      // left out
        ]
        let tasks = [task("1", .done, goal: "g"), task("2", goal: "g"), task("3", .done, milestone: "a"), task("4", milestone: "a"), task("5", milestone: "c")]
        let progress = Planning.goalProgress(goal, milestones: milestones, tasks: tasks, isDone: isDone)
        // Work: 2 direct + 2 under A + 1 for B = 5, of which 1 + 1 + 1 done
        #expect(progress.percent == 60)
        #expect(progress.tasksDone == 2 && progress.tasksTotal == 4)
    }

    @Test func anAchievedGoalIsAHundred() {
        let goal = Goal(id: "g", title: "G", status: "completed", longTerm: false, category: nil, startOn: nil, targetDate: nil)
        #expect(Planning.goalProgress(goal, milestones: [], tasks: [task("1", goal: "g")], isDone: isDone).percent == 100)
    }

    @Test func aTasksGoalIsItsOwnElseItsMilestones() {
        let milestones = [Milestone(id: "m", title: "M", status: "not_started", goalID: "g", startOn: nil, targetDate: nil)]
        #expect(Planning.goalID(of: task("1", milestone: "m"), milestones: milestones) == "g")
        #expect(Planning.goalID(of: task("2", goal: "h", milestone: "m"), milestones: milestones) == "h")
        #expect(Planning.goalID(of: task("3"), milestones: milestones) == nil)
    }

    @Test func deadlinesReadAsChroniclesWritesThem() {
        let today = "2026-12-14"
        #expect(Planning.dueNote("2026-12-06", today: today, isDone: false).text == "8 days late")
        #expect(Planning.dueNote("2026-12-13", today: today, isDone: false).text == "1 day late")
        #expect(Planning.dueNote("2026-12-14", today: today, isDone: false).text == "today")
        #expect(Planning.dueNote("2026-12-15", today: today, isDone: false).text == "tomorrow")
        #expect(Planning.dueNote("2026-12-20", today: today, isDone: false).tone == .soon)
        #expect(Planning.dueNote("2027-01-04", today: today, isDone: false).text == "in 3 wk")
        #expect(Planning.dueNote("2027-02-28", today: today, isDone: false).text == "in 3 mo")
        #expect(Planning.dueNote("2026-12-01", today: today, isDone: true).tone == .done)
        #expect(Planning.shortDay("2026-12-06", today: today) == "Dec 6")
        #expect(Planning.shortDay("2028-01-01", today: today) == "Jan 1, 2028")
        #expect(Planning.plannedText("2026-12-14", today: today, isDone: false) == "Today")
        #expect(Planning.plannedText("2026-12-16", today: today, isDone: false) == "Wed, Dec 16")
    }

    @Test func estimatesReadInMinutesHoursOrWorkingDays() {
        #expect(Planning.estimateLabel(15) == "15 min")
        #expect(Planning.estimateLabel(90) == "1 h 30 min")
        #expect(Planning.estimateLabel(16 * 60) == "16 h")
        #expect(Planning.estimateLabel(5 * 8 * 60) == "5 days")
    }

    @Test func theTimelineIsWholeMonths() {
        let window = Planning.timelineWindow(.year, start: Planning.defaultStart(.year, today: "2026-12-14"))
        #expect(window.from == "2026-11-01" && window.to == "2027-11-01" && window.days == 365)
        #expect(Planning.windowLabel(window) == "Nov 2026 – Oct 2027")
        let ticks = Planning.timelineTicks(.year, window: window)
        #expect(ticks.count == 12)
        #expect(ticks.first?.label == "Nov 2026")
        #expect(ticks[2].label == "Jan 2027" && ticks[2].startsYear)
        #expect(Planning.windowLabel(Planning.timelineWindow(.month, start: "2026-12-14")) == "December 2026")
        #expect(Planning.timelineTicks(.month, window: Planning.timelineWindow(.month, start: "2026-12-01")).map(\.label) == ["Dec 1", "8", "15", "22", "29"])
    }

    @Test func barsAreCutToTheWindowAndOpenOnesAreShort() throws {
        let window = Planning.timelineWindow(.year, start: "2026-11-01")
        let inside = try #require(Planning.barSpan(start: "2026-11-01", end: "2026-11-30", window: window))
        #expect(inside.left == 0 && !inside.cutAtStart && !inside.isOpen)
        let runsOver = try #require(Planning.barSpan(start: "2026-06-01", end: "2028-01-01", window: window))
        #expect(runsOver.cutAtStart && runsOver.cutAtEnd && runsOver.width == 1)
        let open = try #require(Planning.barSpan(start: "2027-01-01", end: nil, window: window))
        #expect(open.isOpen && open.width > 0)
        #expect(Planning.barSpan(start: "2025-01-01", end: "2025-02-01", window: window) == nil)
        let dates = Planning.barDates(startOn: "2027-05-01", targetDate: "2027-03-01", createdDay: nil, today: "2026-12-14")
        #expect(dates.start == "2027-03-01")
    }

    @Test func weeksRunSundayToSaturdayAndMonthsAreWholeWeeks() {
        let week = Planning.week(of: "2026-12-14")
        #expect(week.first == "2026-12-13" && week.last == "2026-12-19")
        #expect(Planning.weekLabel(week) == "Dec 13 – 19")
        let grid = Planning.monthGrid(of: "2026-12-14")
        #expect(grid.count % 7 == 0 && grid.first == "2026-11-29" && grid.last == "2027-01-02")
    }

    @Test func unscheduledSplitsOverdueOpenAndIdeas() {
        let tasks = [task("1", scheduled: "2026-12-10"), task("2", priority: "low"), task("3", priority: "urgent"),
                     task("4", .backlog), task("5", .done), task("6", scheduled: "2026-12-20")]
        let lists = Planning.unscheduled(tasks, today: "2026-12-14", isDone: isDone)
        #expect(lists.overdue.map(\.id) == ["1"])
        #expect(lists.open.map(\.id) == ["3", "2"])
        #expect(lists.ideas.map(\.id) == ["4"])
    }

    @Test func theExportGivesPlanningsFields() throws {
        let export = """
        {"app":"chronicles","kind":"full-export","version":1,"exportedAt":"2026-12-14T14:00:00.000Z",
         "topics":[{"id":3,"name":"Goal"},{"id":4,"name":"Task"}],
         "entries":[
           {"id":10,"content":"","createdAt":"2026-11-19T10:00:00.000Z","updatedAt":"2026-11-19T10:00:00.000Z",
            "metadata":{"_taxonomyId":3,"_customFields":{"goalObjective":"Find a new job","goalCategory":"Career"}}},
           {"id":11,"content":"","createdAt":"2026-11-20T10:00:00.000Z","updatedAt":"2026-11-20T10:00:00.000Z",
            "metadata":{"_taxonomyId":4,"_customFields":{"taskDescription":"Write stories","estimatedMinutes":90,"parentGoalId":10}}}],
         "settings":{"goalCategories":{"added":["Writing"],"hidden":["Home"],"areaOrder":["career","writing"],
           "areas":{"career":{"photo":"misty-hills","vision":"Work I like"},"health":{"photo":"custom"},"writing":{"shown":true}}}}}
        """
        let snapshot = try ExportParser.parse(Data(export.utf8)).snapshot
        #expect(snapshot.goals.first?.createdDay == "2026-11-19")
        #expect(snapshot.tasks.first?.estimatedMinutes == 90)
        let areas = snapshot.vision.areas
        #expect(areas.prefix(2).map(\.name) == ["Career", "Writing"])
        #expect(!areas.contains { $0.name == "Home" })
        #expect(areas.first?.photo == "misty-hills" && areas.first?.vision == "Work I like")
        #expect(areas.first { $0.name == "Health" }?.photo == nil)
        #expect(areas.first { $0.name == "Writing" }?.shown == true)
    }
}
