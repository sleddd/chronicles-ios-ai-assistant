import Foundation
import Testing
@testable import SmithCore

/// Planning: the whole picture for a stretch of days, and several changes as one change.
@Suite struct WeekPlanTests {
    let now = ISO8601DateFormatter().date(from: "2026-11-25T14:00:00Z")!
    let timeZone = TimeZone(identifier: "UTC")!

    final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private var _items: [WriteResult] = []
        func add(_ result: WriteResult) { lock.withLock { _items.append(result) } }
        var items: [WriteResult] { lock.withLock { _items } }
    }

    /// The plan tests' account, plus a goal with a milestone and a task set aside.
    func server() throws -> FakeChronicles {
        let fakeServer = try PlanToolsTests().planServer()
        try fakeServer.put(entry: 80, content: "<p>Launch the shop</p>", metadata: ["_taxonomyId": 16, "_customFields": [
            "goalObjective": "Launch the shop", "goalStatus": "in_progress", "goalType": "short_term", "targetDate": "2026-12-20"]])
        try fakeServer.put(entry: 81, content: "<p>Photos done</p>", metadata: ["_taxonomyId": 17, "_customFields": [
            "milestoneObjective": "Photos done", "milestoneStatus": "planned", "isCompleted": false, "parentGoalId": 80, "targetDate": "2026-12-01"]])
        try fakeServer.put(entry: 14, content: "<p>Learn pottery</p>", metadata: ["_taxonomyId": 1, "_customFields": [
            "taskDescription": "Learn pottery", "isCompleted": false, "isBacklog": true, "priority": "none"]])
        try fakeServer.put(entry: 15, content: "<p>Write product copy</p>", metadata: ["_taxonomyId": 1, "_customFields": [
            "taskDescription": "Write product copy", "isCompleted": false, "priority": "none", "parentGoalId": 80]])
        return fakeServer
    }

    struct Setup {
        var plan: LocalTool
        var review: LocalTool
        var writer: ChroniclesWriter
        var snapshot: ChroniclesSnapshot
        var results: Results
    }

    func setup(_ server: FakeChronicles) async throws -> Setup {
        let (client, session) = try await PlanToolsTests().unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        let snapshot = try await sync.refresh(now: now).snapshot
        let writer = ChroniclesWriter(client: client, session: session)
        let results = Results()
        let actionContext = ChroniclesActionContext(
            writer: { writer }, snapshot: { snapshot }, topicID: { await sync.topicID(named: $0) }, hiddenTopicIDs: { [6] },
            estimateNutrients: { _, _, _ in nil }, didWrite: { results.add($0) }, now: { self.now }, timeZone: timeZone)
        return Setup(plan: ApplyPlanTool(actionContext), review: PlanReviewTool(snapshot: { snapshot }, today: { "2026-11-25" }),
                     writer: writer, snapshot: snapshot, results: results)
    }

    func fields(_ server: FakeChronicles, _ id: Int) -> JSONValue { server.decrypt(id)?.1["_customFields"] ?? [:] }

    @Test func whereThingsStandIsReadFromChronicles() async throws {
        let planSetup = try await setup(try server())
        func task(_ id: String) throws -> PlanTask { try #require(planSetup.snapshot.tasks.first { $0.id == id }) }
        #expect(Commitment.of(try task("11")) == .committed)   // has a day
        #expect(Commitment.of(try task("13")) == .committed)   // has a deadline
        #expect(Commitment.of(try task("15")) == .wanted)      // no day yet
        #expect(Commitment.of(try task("14")) == .setAside)    // backlog
        #expect(Commitment.of(try #require(planSetup.snapshot.goals.first)) == .workingOn)
        #expect(Commitment.of(status: "paused") == .setAside)
        #expect(Commitment.of(status: "completed") == .done)
    }

    @Test func reviewGivesTheWholePicture() async throws {
        let planSetup = try await setup(try server())
        let reviewText = try await planSetup.review.run(["from": "2026-11-25", "to": "2026-12-01"])
        #expect(reviewText.contains("Scheduled: Get passport [committed, 09:00, id 11]"))
        #expect(reviewText.contains("Scheduled: Book flights [committed, medium priority, blocked by: Get passport; waiting on Dana's reply, id 12]"))
        #expect(reviewText.contains("Event: Dentist (10:00–11:00, id 60)"))
        #expect(reviewText.contains("Event: Team sync (09:30, repeats, id 62)"))
        #expect(reviewText.contains("Deadlines in these days (1):\n  Call the bank [committed, low priority, not scheduled for a day, deadline 2026-11-27, id 13]"))
        #expect(reviewText.contains("Wanted, no day yet (1):\n  Write product copy [wanted, goal: Launch the shop, id 15]"))
        #expect(reviewText.contains("Set aside (1):\n  Learn pottery [set aside, id 14]"))
        #expect(reviewText.contains("Goal: Launch the shop [working on, target 2026-12-20, id 80]: 1 open tasks, 0 planned in these days, 1 with no day"))
        #expect(reviewText.contains("Milestone: Photos done [committed, target 2026-12-01, id 81]"))
        #expect(reviewText.contains("Load: 3 tasks over 7 days. Fullest: Wed 25 Nov (3 tasks)."))
        // Their own notes on a task never come along
        #expect(!reviewText.contains("Some notes of their own") && !reviewText.contains("CANARY"))
    }

    let plan: JSONValue = [
        "title": "This week cleared for the shop",
        "reason": "They asked for room to work on the launch.",
        "changes": [
            ["kind": "task", "id": "11", "date": "2026-11-27", "why": "The passport office is shut until Friday."],
            ["kind": "task", "id": "15", "date": "2026-11-26", "priority": "high", "why": "It is the next step for the shop."],
            ["kind": "task", "id": "13", "status": "set_aside", "why": "Not needed this week."],
            ["kind": "event", "id": "60", "date": "2026-11-28", "time": "14:00", "why": "Keeps Thursday free."],
            ["kind": "goal", "name": "launch shop", "target_date": "2026-12-27", "why": "A week of slack."],
            ["kind": "milestone", "id": "81", "status": "in_progress", "target_date": "2026-12-05", "why": "Photos start now."],
        ],
        "left_alone": ["The conference: its dates are fixed."],
    ]

    @Test func aPlanIsShownFirstWhenItIsSmithsIdea() async throws {
        let server = try server()
        let planSetup = try await setup(server)
        var planInput = plan.object ?? [:]; planInput["explicit"] = false
        let before = server.calls.filter { $0.hasPrefix("PUT") || $0.hasPrefix("POST /api/entries") }.count
        let reply = try await planSetup.plan.run(.object(planInput))
        #expect(reply.hasPrefix("Not done; nothing is saved."))
        #expect(reply.contains("Task \"Get passport\": planned for Fri 27 Nov (was Wed 25 Nov). Why: The passport office is shut until Friday."))
        #expect(server.calls.filter { $0.hasPrefix("PUT") || $0.hasPrefix("POST /api/entries") }.count == before)
        #expect(planSetup.results.items.isEmpty)
        #expect(fields(server, 11)["scheduledDate"]?.string == "2026-11-25")
    }

    @Test func aPlanIsOneChangeRecordedAndUndoneTogether() async throws {
        let server = try server()
        let planSetup = try await setup(server)
        var planInput = plan.object ?? [:]; planInput["explicit"] = true
        let reply = try await planSetup.plan.run(.object(planInput))
        #expect(reply.hasPrefix("Changed the plan: This week cleared for the shop (6 items)."))
        // What depended on it: the flights now come before the passport they wait on
        #expect(reply.contains("Out of order: \"Book flights\" (Wed 25 Nov) is blocked by \"Get passport\", which is planned later (Fri 27 Nov)."))
        #expect(reply.contains("Left alone:\n- The conference: its dates are fixed."))

        #expect(fields(server, 11)["scheduledDate"]?.string == "2026-11-27")
        #expect(fields(server, 11)["scheduledTime"]?.string == "09:00")
        #expect(fields(server, 15)["scheduledDate"]?.string == "2026-11-26")
        #expect(fields(server, 15)["priority"]?.string == "high")
        #expect(fields(server, 13)["isBacklog"]?.bool == true)
        #expect(fields(server, 60)["startDate"]?.string == "2026-11-28")
        #expect(fields(server, 60)["startTime"]?.string == "14:00")
        #expect(fields(server, 60)["endTime"]?.string == "15:00")   // the same hour long
        #expect(fields(server, 80)["targetDate"]?.string == "2026-12-27")
        #expect(fields(server, 80)["goalStatus"]?.string == "in_progress")
        #expect(fields(server, 81)["milestoneStatus"]?.string == "in_progress")
        #expect(fields(server, 81)["targetDate"]?.string == "2026-12-05")
        // Their own notes on the task are untouched
        #expect(server.decrypt(13)?.0 == "<p>Some notes of their own</p>")

        // One result, good for hours, and a record in Chronicles to read
        #expect(planSetup.results.items.count == 1)
        let result = try #require(planSetup.results.items.first)
        #expect(result.keepFor == planUndoWindow)
        let recordID = try #require(server.created.last)
        let record = try #require(server.decrypt(recordID))
        #expect(record.1["_taxonomyId"]?.int == 18)   // AI Memory
        #expect(EntryTags.of(record.1["_customFields"]) == ["change"])
        for part in ["Smith changed the plan: This week cleared for the shop", "Why: They asked for room to work on the launch.",
                     "Changed (6):", "What depended on it:", "Left alone:", "To undo:"] {
            #expect(record.0.contains(part), "record lacks: \(part)")
        }

        // One undo puts every item back, and the record says so
        try await planSetup.writer.undo(try #require(result.undo))
        #expect(fields(server, 11)["scheduledDate"]?.string == "2026-11-25")
        #expect(fields(server, 15)["scheduledDate"] == nil)
        #expect(fields(server, 15)["priority"]?.string == "none")
        #expect(fields(server, 13)["isBacklog"] == nil)
        #expect(fields(server, 60)["startDate"]?.string == "2026-11-26")
        #expect(fields(server, 60)["endTime"]?.string == "11:00")
        #expect(fields(server, 80)["targetDate"]?.string == "2026-12-20")
        #expect(fields(server, 81)["milestoneStatus"]?.string == "planned")
        #expect(server.decrypt(recordID)?.0.hasPrefix("<p>UNDONE.") == true)
    }

    @Test func onePlanItemThatCannotBeDoneStopsTheWholePlan() async throws {
        let server = try server()
        let planSetup = try await setup(server)
        let reply = try await planSetup.plan.run([
            "title": "Move things", "reason": "They asked.", "explicit": true,
            "changes": [
                ["kind": "task", "id": "11", "date": "2026-11-27", "why": "Later is better."],
                ["kind": "event", "id": "62", "date": "2026-11-27", "why": "Make room."],          // repeats
                ["kind": "task", "id": "404", "date": "2026-11-27", "why": "Later."],               // no such task
                ["kind": "goal", "id": "80", "status": "completed", "why": "Done."],                 // not from a plan
                ["kind": "task", "id": "12", "date": "tomorrow", "why": "Later."],                  // not a day
                ["kind": "task", "id": "10", "date": "2026-11-27"],                                  // no why
            ],
        ])
        #expect(reply.hasPrefix("Nothing was changed."))
        #expect(reply.contains("Change 2: \"Team sync\" repeats"))
        #expect(reply.contains("Change 3: No task has that id."))
        #expect(reply.contains("Change 4: \"Launch the shop\": a goal's status must be one of new, planned, in_progress, paused."))
        #expect(reply.contains("Change 5: \"Book flights\": date must be YYYY-MM-DD or \"none\"."))
        #expect(reply.contains("Change 6: it has no \"why\"."))
        #expect(fields(server, 11)["scheduledDate"]?.string == "2026-11-25")
        #expect(planSetup.results.items.isEmpty)
    }

    @Test func goodMorningAndGoodNightOnTheirOwnOpenAndCloseTheDay() {
        #expect(DayGreeting.of("Good morning!") == .morning)
        #expect(DayGreeting.of("morning, Sam") == .morning)
        #expect(DayGreeting.of("Good morning Jeeves.", name: "Jeeves") == .morning)
        #expect(DayGreeting.of("Goodnight") == .night)
        #expect(DayGreeting.of("good night, Sam 🌙") == .night)
        // With anything else in it, it is just a message
        #expect(DayGreeting.of("Good morning, did the parcel come?") == nil)
        #expect(DayGreeting.of("It was a good night out") == nil)
        #expect(DayGreeting.of("This morning was rough") == nil)
        #expect(DayGreeting.of("") == nil)
        // A review is short: the list goes on the screen, and only what needs them is said
        for note in [DayGreeting.morning.note(goalMention: false), DayGreeting.night.note(goalMention: false)] {
            #expect(note.contains("show_day_list") && note.contains("never the whole") && note.contains("about today"))
        }
        #expect(DayGreeting.morning.note(goalMention: true).contains("a goal in progress"))
        #expect(!DayGreeting.morning.note(goalMention: false).contains("a goal in progress"))
        #expect(DayGreeting.of("Good evening, Sam") == .night)
        // He asks first: the day is not read out until they say yes
        #expect(DayGreeting.morning.note(goalMention: false).contains("asking whether they would like you to review their day"))
        #expect(DayGreeting.morning.note(goalMention: false).contains("Do not go through their day"))
        #expect(DayGreeting.night.note(goalMention: false).contains("review the day, manage anything left over, or add anything to remember"))
    }

    @Test func theDayListForTheScreenIsTitlesOnlyMostPressingFirst() async throws {
        let planSetup = try await setup(try server())
        let overview = DayOverview.make(planSetup.snapshot, today: "2026-11-26")
        let sections = DayReview.sections(overview)
        // Today and what is overdue: nothing from the days ahead
        #expect(sections.map(\.title) == ["Priorities", "Overdue"])
        #expect(sections[0].items == ["Ship the deck", "Call Mum"])
        // Yesterday's open tasks, the most important first; no dates or times in the lines
        #expect(sections[1].items == ["Finish launch deck", "Book flights", "Get passport"])
        let tool = ShowDayListTool { sections }
        #expect(try await tool.run([:]) == "The list is on their screen now: Priorities (2), Overdue (3). Mention that it is there, as one part of what you say; no need to read it out.")
        #expect(try await ShowDayListTool { [] }.run([:]).hasPrefix("Nothing is on today's list"))
    }
}
