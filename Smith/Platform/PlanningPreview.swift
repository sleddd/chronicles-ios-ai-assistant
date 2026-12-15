#if DEBUG && os(macOS)
import SwiftUI
import SmithCore

/// Debug builds only, drawn by `--design-preview`: Planning's six views at a phone's width and at an
/// iPad's, from a made-up Chronicles export (never the person's data), its days counted from today.
struct PlanningPreview: View {
    let board: PlanningBoard
    let wide: Bool

    init(wide: Bool) {
        self.wide = wide
        let snapshot = (try? ExportParser.parse(Data(Self.export.utf8)).snapshot) ?? ChroniclesSnapshot(exportedAt: Date())
        board = PlanningBoard(snapshot: snapshot, ticker: AppModel.shared.ticker, today: Day.key())
    }

    var body: some View {
        let width: CGFloat = wide ? 980 : 390
        HStack(alignment: .top, spacing: 24) {
            column(width: width) {
                UnderlineTabBar(tabs: PlanningScreen.Tab.allCases, selection: .constant(.vision)) { $0.title }
                PlanningVisionTab(board: board, width: width - 48) {}
                UnderlineTabBar(tabs: PlanningScreen.Tab.allCases, selection: .constant(.goals)) { $0.title }
                PlanningGoalsTab(board: board, isWide: wide)
            }
            column(width: width) {
                PlanningMilestonesTab(board: board, isWide: wide)
                PlanningTasksTab(board: board, isWide: wide)
            }
            column(width: width) {
                PlanningRoadmapTab(board: board, isWide: wide)
                PlanningPlannerTab(board: board, isWide: wide)
            }
        }
        .padding(24)
        .background(Color(red: 0.2, green: 0.2, blue: 0.24))
        .environment(AppModel.shared)
        .environment(\.colorScheme, .dark)
    }

    private func column<Content: View>(width: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 28) { content() }
            .padding(24)
            .frame(width: width, alignment: .topLeading)
            .background { ScreenBackground() }
            .foregroundStyle(Theme.text)
    }

    private static func day(_ offset: Int) -> String { Day.addDays(Day.key(), offset) }

    private static var export: String {
        func entry(_ id: Int, _ topic: Int, _ fields: String) -> String {
            """
            {"id":\(id),"content":"","createdAt":"\(day(-40))T10:00:00.000Z","updatedAt":"\(day(-1))T10:00:00.000Z",
             "metadata":{"_taxonomyId":\(topic),"_customFields":{\(fields)}}}
            """
        }
        let entries = [
            entry(1, 1, #""goalObjective":"Run a half marathon","goalCategory":"Health","goalStatus":"in_progress","targetDate":"\#(day(120))""#),
            entry(2, 1, #""goalObjective":"Ship the garden planner app","goalCategory":"Career","goalStatus":"in_progress","startOn":"\#(day(-25))","targetDate":"\#(day(75))""#),
            entry(3, 1, #""goalObjective":"Learn to paint with watercolours","goalCategory":"Career","goalStatus":"planned","startOn":"\#(day(20))""#),
            entry(4, 1, #""goalObjective":"Build a three-month cushion","goalCategory":"Finances","goalStatus":"in_progress","startOn":"\#(day(-60))","targetDate":"\#(day(200))""#),
            entry(10, 2, #""milestoneObjective":"Beta in friends’ hands","parentGoalId":2,"startOn":"\#(day(-25))","targetDate":"\#(day(20))""#),
            entry(11, 2, #""milestoneObjective":"Listed on the store","parentGoalId":2,"startOn":"\#(day(21))","targetDate":"\#(day(75))""#),
            entry(12, 2, #""milestoneObjective":"First 10 km without stopping","parentGoalId":1,"isCompleted":true,"targetDate":"\#(day(-5))""#),
            entry(20, 3, #""taskDescription":"Sketch the onboarding screens","parentMilestoneId":10,"isCompleted":true,"scheduledDate":"\#(day(-2))""#),
            entry(21, 3, #""taskDescription":"Write the release notes","parentMilestoneId":10,"scheduledDate":"\#(day(0))","scheduledTime":"10:00","estimatedMinutes":90,"priority":"high""#),
            entry(22, 3, #""taskDescription":"Send invites to beta testers","parentMilestoneId":10,"deadline":"\#(day(-3))","priority":"urgent""#),
            entry(23, 3, #""taskDescription":"Long run, 12 km","parentGoalId":1,"scheduledDate":"\#(day(1))","scheduledTime":"07:30","estimatedMinutes":75"#),
            entry(24, 3, #""taskDescription":"Compare savings accounts","parentGoalId":4,"estimatedMinutes":45"#),
            entry(25, 3, #""taskDescription":"Try a colour-mixing course","parentGoalId":3,"isBacklog":true"#),
            entry(26, 3, #""taskDescription":"Set up the app’s privacy page","parentMilestoneId":11,"scheduledDate":"\#(day(0))","scheduledTime":"14:00","estimatedMinutes":60"#),
            entry(30, 4, #""eventName":"Dentist","startDate":"\#(day(0))","startTime":"11:30","endTime":"12:15""#),
        ].joined(separator: ",")
        return """
        {"app":"chronicles","kind":"full-export","version":1,"exportedAt":"\(day(0))T08:00:00.000Z",
         "topics":[{"id":1,"name":"Goal"},{"id":2,"name":"Milestone"},{"id":3,"name":"Task"},{"id":4,"name":"Event"}],
         "entries":[\(entries)],
         "settings":{"goalCategories":{"added":[],"hidden":[],
           "vision":"Steady mornings, work I am proud of, and enough set aside that a surprise bill is only a surprise.",
           "areas":{"health":{"vision":"Strong enough to say yes to a long walk any day."}}}}}
        """
    }
}
#endif
