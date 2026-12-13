import Foundation
import Testing
@testable import SmithCore

/// Editing the plan: tasks, blockers, deleting, priorities, events and tags.
@Suite struct PlanToolsTests {
    let now = ISO8601DateFormatter().date(from: "2026-11-25T14:00:00Z")!
    let timeZone = TimeZone(identifier: "UTC")!

    /// The seeded account, plus two more tasks, a priorities list, two events and two tagged journal entries.
    func planServer() throws -> FakeChronicles {
        let server = try seededServer()
        try server.put(entry: 11, content: "<p>Get passport</p>", metadata: ["_taxonomyId": 1, "_customFields": [
            "taskDescription": "Get passport", "isCompleted": false, "scheduledDate": "2026-11-25", "scheduledTime": "09:00", "priority": "none"]])
        try server.put(entry: 12, content: "<p>Book flights</p>", metadata: ["_taxonomyId": 1, "_customFields": [
            "taskDescription": "Book flights", "isCompleted": false, "scheduledDate": "2026-11-25", "priority": "medium",
            "blockers": [["id": "b1", "taskId": 11], ["id": "b2", "note": "  waiting on\nDana's reply  "], ["id": "b3", "taskId": 999], ["note": ""]]]])
        try server.put(entry: 13, content: "<p>Some notes of their own</p>", metadata: ["_taxonomyId": 1, "_customFields": [
            "taskDescription": "Call the bank", "isCompleted": false, "deadline": "2026-11-27", "priority": "low"]])
        try server.put(entry: 60, content: "<p>Dentist</p>", metadata: ["_taxonomyId": 8, "_customFields": [
            "eventName": "Dentist", "startDate": "2026-11-26", "startTime": "10:00", "endTime": "11:00", "endDate": "", "allDay": false]])
        try server.put(entry: 61, content: "<p>Conference</p>", metadata: ["_taxonomyId": 8, "_customFields": [
            "eventName": "Conference", "startDate": "2026-12-01", "endDate": "2026-12-03", "allDay": true]])
        try server.put(entry: 62, content: "<p>Team sync</p>", metadata: ["_taxonomyId": 8, "_customFields": [
            "eventName": "Team sync", "startDate": "2026-11-02", "startTime": "09:30", "allDay": false, "repeat": "weekly", "repeatInterval": 1]])
        try server.put(entry: 70, content: "<p>Priorities: 11/25/2026</p>", metadata: ["_taxonomyId": 9, "_customFields": [
            "priorities": [["id": "p1", "text": "Ship the deck", "done": false], ["id": "p2", "text": "Call Mum", "done": false]]]])
        try server.put(entry: 21, content: "<p>CANARY-TAGGED-JOURNAL-4Z private words</p>", metadata: ["_taxonomyId": 2, "_customFields": ["tags": ["Travel", "travel", " work  trip ", 5]]])
        try server.put(entry: 22, content: "<p>CANARY-IDEA-8Q</p>", metadata: ["_taxonomyId": 7, "_customFields": ["tags": ["ideas"]]])
        return server
    }

    func unlocked(_ server: FakeChronicles) async throws -> (ChroniclesClient, ChroniclesSession) {
        let client = ChroniclesClient(transport: server)
        guard case .unlocked(let session) = try await client.signIn(email: FakeChronicles.email, password: FakeChronicles.password) else {
            Issue.record("expected unlock"); throw ChroniclesError.locked
        }
        return (client, session)
    }

    struct Setup {
        var tools: [LocalTool]
        var writer: ChroniclesWriter
        var snapshot: ChroniclesSnapshot
        var journal: [TransientJournalEntry]
        func tool(_ name: String) -> LocalTool { tools.first { $0.name == name }! }
    }

    func setup(_ server: FakeChronicles, writes: Collector = Collector(), tagged: [TaggedEntry]? = nil) async throws -> Setup {
        let (client, session) = try await unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        let refreshed = try await sync.refresh(now: now)
        let snapshot = refreshed.snapshot
        let writer = ChroniclesWriter(client: client, session: session)
        let records = refreshed.journal.map { entry in JournalRecord(id: entry.id, day: entry.day, topicIDs: entry.topicIDs, fingerprint: "x", tags: entry.tags.isEmpty ? nil : entry.tags) }
        let visible = tagged ?? TaggedEntry.visible(records, mode: .general, neverMention: [], topics: snapshot.topics)
        var actionContext = ChroniclesActionContext(
            writer: { writer }, snapshot: { snapshot }, topicID: { await sync.topicID(named: $0) }, hiddenTopicIDs: { [6] },
            estimateNutrients: { _, _, _ in nil }, didWrite: { writes.add($0.summary) }, now: { self.now }, timeZone: timeZone)
        actionContext.taggedEntries = { visible }
        return Setup(tools: ChroniclesActionTools.all(actionContext, userMessage: ""), writer: writer, snapshot: snapshot, journal: refreshed.journal)
    }

    func fields(_ server: FakeChronicles, _ id: Int) -> JSONValue { server.decrypt(id)?.1["_customFields"] ?? [:] }

    // MARK: reading

    @Test func blockersTypesAndTagsAreRead() async throws {
        let fixture = try await setup(try planServer())
        let flights = try #require(fixture.snapshot.tasks.first { $0.id == "12" })
        // Tidied: one line, the empty note dropped, the missing task kept (it just doesn't block)
        #expect(flights.blockers.map(\.note) == [nil, "waiting on Dana's reply", nil])
        #expect(flights.blockerWords(in: fixture.snapshot.tasks) == ["Get passport", "waiting on Dana's reply"])
        #expect(fixture.snapshot.priorities?.entryID == "70")
        #expect(fixture.snapshot.priorities?.items.map(\.id) == ["p1", "p2"])
        let travel = try #require(fixture.journal.first { $0.id == "21" })
        #expect(travel.tags == ["Travel", "work trip"])
        #expect(fixture.snapshot.taskTypes == ["Regular task", "Small victory"])
    }

    @Test func aDoneTaskNoLongerBlocks() async throws {
        var snapshot = try await setup(try planServer()).snapshot
        let passportIndex = try #require(snapshot.tasks.firstIndex { $0.id == "11" })
        snapshot.tasks[passportIndex].status = .done
        let flights = try #require(snapshot.tasks.first { $0.id == "12" })
        #expect(flights.blockerWords(in: snapshot.tasks) == ["waiting on Dana's reply"])
    }

    @Test func todayShowsWhatIsBlocked() async throws {
        let snapshot = try await setup(try planServer()).snapshot
        let overview = DayOverview.make(snapshot, today: "2026-11-25")
        #expect(overview.blockedBy["12"] == ["Get passport", "waiting on Dana's reply"])
        #expect(overview.blockedTasks.map(\.title) == ["Book flights"])
        #expect(overview.nextTask?.title == "Get passport")
        #expect(overview.priorityItems.map(\.text) == ["Ship the deck", "Call Mum"])
        #expect(overview.contextText().contains("Book flights (medium priority, blocked by: Get passport; waiting on Dana's reply)"))
    }

    @Test func findTasksShowsIdsTypesAndBlockers() async throws {
        let snapshot = try await setup(try planServer()).snapshot
        let reply = try await FindTasksTool { snapshot }.run(["blocked_only": true])
        #expect(reply.contains("- Book flights (todo, scheduled 2026-11-25, medium priority, blocked by: Get passport; waiting on Dana's reply, id 12)"))
        #expect(!reply.contains("Finish launch deck"))
        #expect(reply.contains("Task types: Regular task, Small victory."))
    }

    @Test func olderSavedSnapshotsStillOpen() throws {
        // Saved before blockers, task types and priority ids were read
        let json = #"{"exportedAt":0,"tasks":[{"id":"1","title":"T","status":"todo","priority":"none","openChecklistItems":0}],"goals":[],"milestones":[],"calendar":[],"habits":[],"medications":[],"doseLogs":[],"priorities":{"day":"2026-11-25","items":[{"text":"A","done":false}]},"vision":{"areas":[]},"bills":[],"topics":{},"wellness":[]}"#
        let snapshot = try JSONDecoder().decode(ChroniclesSnapshot.self, from: Data(json.utf8))
        #expect(snapshot.tasks[0].blockers.isEmpty && snapshot.tasks[0].taskType == nil)
        #expect(snapshot.priorities?.entryID == nil)
        let journalRecord = try JSONDecoder().decode(JournalRecord.self, from: Data(#"{"id":"1","day":"2026-11-25","topicIDs":[],"fingerprint":"f","themes":[]}"#.utf8))
        #expect(journalRecord.tags == nil)
    }

    // MARK: tasks

    @Test func editTaskAsksFirstThenMovesItAndUndoes() async throws {
        let server = try planServer()
        let fixture = try await setup(server)
        let ask = try await fixture.tool("edit_task").run(["task": "launch deck", "date": "2026-11-28", "explicit": false])
        #expect(ask.hasPrefix("Not done.") && ask.contains("planned for Sat 28 Nov"))
        #expect(fields(server, 10)["scheduledDate"]?.string == "2026-11-25")

        let reply = try await fixture.tool("edit_task").run(["task": "launch deck", "date": "2026-11-28", "time": "15:30", "priority": "urgent",
                                                    "type": "small victory", "explicit": true])
        #expect(reply == "Changed \"Finish launch deck\": planned for Sat 28 Nov, at 15:30, urgent priority, type Small victory.")
        let taskFields = fields(server, 10)
        #expect(taskFields["scheduledDate"]?.string == "2026-11-28" && taskFields["scheduledTime"]?.string == "15:30")
        #expect(taskFields["priority"]?.string == "urgent" && taskFields["taskType"]?.string == "Small victory")
        #expect(taskFields["isCompleted"]?.bool == false)   // untouched

        try await fixture.writer.undo(.restoreFields(id: 10, fields: ["scheduledDate": "2026-11-25", "scheduledTime": nil, "priority": "high", "taskType": nil]))
        #expect(fields(server, 10)["scheduledDate"]?.string == "2026-11-25" && fields(server, 10)["scheduledTime"] == nil)
    }

    @Test func clearingTheDateClearsTheTimeAndUnknownTypesAreRefused() async throws {
        let server = try planServer()
        let fixture = try await setup(server)
        _ = try await fixture.tool("edit_task").run(["task": "passport", "date": "none", "explicit": true])
        #expect(fields(server, 11)["scheduledDate"]?.string == "" && fields(server, 11)["scheduledTime"]?.string == "")
        let bad = try await fixture.tool("edit_task").run(["task": "passport", "type": "Errand", "explicit": true])
        #expect(bad.contains("no task type called \"Errand\""))
        let badDate = try await fixture.tool("edit_task").run(["task": "passport", "date": "Friday", "explicit": true])
        #expect(badDate == "date must be YYYY-MM-DD.")
    }

    @Test func renamingKeepsTextOfTheirOwn() async throws {
        let server = try planServer()
        let fixture = try await setup(server)
        _ = try await fixture.tool("edit_task").run(["task": "launch deck", "title": "Finish the launch deck", "explicit": true])
        #expect(server.decrypt(10)?.0 == "<p>Finish the launch deck</p>")
        _ = try await fixture.tool("edit_task").run(["task": "bank", "title": "Ring the bank", "explicit": true])
        #expect(server.decrypt(13)?.0 == "<p>Some notes of their own</p>")
        #expect(fields(server, 13)["taskDescription"]?.string == "Ring the bank")
    }

    @Test func blockersAddRemoveAndClear() async throws {
        let server = try planServer()
        let fixture = try await setup(server)
        let tool = fixture.tool("task_blockers")
        #expect(try await tool.run(["task": "launch deck", "action": "add", "note": "waiting on the numbers", "explicit": false]).hasPrefix("Not done."))
        #expect(try await tool.run(["task": "launch deck", "action": "add", "blocked_by_task": "launch deck", "explicit": true]) == "A task can't block itself.")
        #expect(try await tool.run(["task": "launch deck", "action": "add", "blocked_by_task": "bank", "explicit": true])
                == "\"Finish launch deck\" is now blocked by \"Call the bank\".")
        _ = try await tool.run(["task": "launch deck", "action": "add", "note": "waiting on the numbers", "explicit": true])
        let list = fields(server, 10)["blockers"]?.array ?? []
        #expect(list.count == 2)
        #expect(list[0]["taskId"]?.int == 13 && list[1]["note"]?.string == "waiting on the numbers")
        #expect(list.allSatisfy { ($0["id"]?.string ?? "").count > 8 })

        // Removing from Smith's view of the task (the flights' Dana note)
        #expect(try await tool.run(["task": "flights", "action": "remove", "which": "Dana", "explicit": true]) == "Took that blocker off \"Book flights\".")
        #expect((fields(server, 12)["blockers"]?.array ?? []).map { $0["id"]?.string } == ["b1", "b3"])
        #expect(try await tool.run(["task": "flights", "action": "clear", "explicit": true]) == "Cleared the blockers on \"Book flights\".")
        #expect(fields(server, 12)["blockers"]?.array?.isEmpty == true)
    }

    @Test func aBlockerSavedWithoutAnIdCanStillBeRemoved() async throws {
        let server = try planServer()
        // No ids: every read makes new ones, so Smith's copy and the fresh read differ
        try server.put(entry: 12, content: "<p>Book flights</p>", metadata: ["_taxonomyId": 1, "_customFields": [
            "taskDescription": "Book flights", "isCompleted": false, "priority": "medium",
            "blockers": [["taskId": 11], ["note": "waiting on Dana"]]]])
        let fixture = try await setup(server)
        let tool = fixture.tool("task_blockers")
        #expect(try await tool.run(["task": "flights", "action": "remove", "which": "Dana", "explicit": true]) == "Took that blocker off \"Book flights\".")
        let left = fields(server, 12)["blockers"]?.array ?? []
        #expect(left.count == 1 && left[0]["taskId"]?.int == 11)
        // Gone in Chronicles since Smith looked: said so, not claimed
        #expect(try await tool.run(["task": "flights", "action": "remove", "which": "Dana", "explicit": true])
                == "That blocker wasn't on \"Book flights\" any more; nothing was changed.")
    }

    @Test func deleteKeepsACopyAndUndoPutsItBack() async throws {
        let server = try planServer()
        let writes = Collector()
        let fixture = try await setup(server, writes: writes)
        #expect(try await fixture.tool("delete_task").run(["task": "bank", "explicit": false]).hasPrefix("Not done."))
        #expect(server.entries[13] != nil)
        let reply = try await fixture.tool("delete_task").run(["task": "bank", "explicit": true])
        #expect(reply == "Deleted the task \"Call the bank\". Chronicles keeps a copy for two weeks.")
        #expect(server.entries[13] == nil)
        let change = try #require(server.keptDeletes.keys.first)
        try await fixture.writer.undo(.restoreDeleted(changeID: change))
        #expect(server.entries[13] != nil)
        #expect(fields(server, 13)["taskDescription"]?.string == "Call the bank")
    }

    @Test func deleteOnAnOlderChroniclesSaysSo() async throws {
        let server = try planServer()
        server.mode = "oldDelete"
        let fixture = try await setup(server)
        let reply = try await fixture.tool("delete_task").run(["task": "bank", "explicit": true])
        #expect(reply.contains("didn't let Smith delete it"))
        #expect(server.entries[13] != nil)
    }

    @Test func ambiguousNamesAskWhichOne() async throws {
        let fixture = try await setup(try planServer())
        let none = try await fixture.tool("edit_task").run(["task": "groceries", "priority": "low", "explicit": true])
        #expect(none == "No task matches \"groceries\".")
        let two = try await fixture.tool("edit_task").run(["task": "book bank", "priority": "low", "explicit": true])
        #expect(two.hasPrefix("Which one?"))
    }

    // MARK: priorities

    @Test func prioritiesListChanges() {
        let items: [PriorityList.Item] = [.init(text: "Ship the deck", done: false, id: "p1"), .init(text: "Call Mum", done: false, id: "p2")]
        let (added, addMessage) = EditPrioritiesTool.apply("add", to: items, item: nil, text: "Pay rent", position: 1)
        #expect(added?.map(\.text) == ["Pay rent", "Ship the deck", "Call Mum"] && addMessage == "added \"Pay rent\" to the priorities")
        let (moved, _) = EditPrioritiesTool.apply("move", to: items, item: "mum", text: nil, position: 1)
        #expect(moved?.map(\.id) == ["p2", "p1"])
        let (done, _) = EditPrioritiesTool.apply("done", to: items, item: "2", text: nil, position: nil)
        #expect(done?[1].done == true)
        let (renamed, _) = EditPrioritiesTool.apply("rename", to: items, item: "deck", text: "Ship the launch deck", position: nil)
        #expect(renamed?[0].text == "Ship the launch deck" && renamed?[0].id == "p1")
        let (gone, removeMessage) = EditPrioritiesTool.apply("remove", to: items, item: "9", text: nil, position: nil)
        #expect(gone == nil && removeMessage == "There's no number 9 on the list.")
        let (fresh, freshMessage) = EditPrioritiesTool.apply("new_list", to: items, item: nil, text: "Pay rent", position: nil)
        #expect(fresh?.map(\.text) == ["Pay rent"] && freshMessage == "started a new priorities list with \"Pay rent\"")
        #expect(EditPrioritiesTool.apply("new_list", to: items, item: nil, text: nil, position: nil).0 == [])
    }

    @Test func aNewPrioritiesListIsANewEntryAndTheOldOneStays() async throws {
        let server = try planServer()
        let fixture = try await setup(server)
        #expect(try await fixture.tool("edit_priorities").run(["action": "new_list", "explicit": false]).contains("start a new priorities list"))
        #expect(server.created.isEmpty)
        #expect(try await fixture.tool("edit_priorities").run(["action": "new_list", "text": "Pay rent", "explicit": true])
                == "Started a new priorities list with \"Pay rent\".")
        let newList = fields(server, try #require(server.created.last))["priorities"]?.array ?? []
        #expect(newList.map { $0["text"]?.string } == ["Pay rent"])
        #expect(fields(server, 70)["priorities"]?.array?.count == 2, "the old list is kept")
    }

    @Test func prioritiesAreSavedToTheNewestList() async throws {
        let server = try planServer()
        let fixture = try await setup(server)
        let reply = try await fixture.tool("edit_priorities").run(["action": "done", "item": "mum", "explicit": true])
        #expect(reply == "Ticked off \"Call Mum\".")
        let list = fields(server, 70)["priorities"]?.array ?? []
        #expect(list.map { $0["id"]?.string } == ["p1", "p2"] && list[1]["done"]?.bool == true)
        #expect(try await fixture.tool("edit_priorities").run(["action": "add", "text": "Pay rent", "explicit": false]).contains("add \"Pay rent\""))
        #expect(try await fixture.tool("edit_priorities").run(["action": "done", "item": "deck", "explicit": false]).contains("The change: tick off \"Ship the deck\""))
    }

    @Test func aPriorityIsFoundByIdWhenTheListWasReordered() async throws {
        let server = try planServer()
        let fixture = try await setup(server)
        // Reordered in Chronicles after Smith looked: number 2 was "Call Mum" and still means it
        try server.put(entry: 70, content: "<p>Priorities: 11/25/2026</p>", metadata: ["_taxonomyId": 9, "_customFields": [
            "priorities": [["id": "p2", "text": "Call Mum", "done": false], ["id": "p1", "text": "Ship the deck", "done": false]]]])
        #expect(try await fixture.tool("edit_priorities").run(["action": "done", "item": "2", "explicit": true]) == "Ticked off \"Call Mum\".")
        let list = fields(server, 70)["priorities"]?.array ?? []
        #expect(list[0]["id"]?.string == "p2" && list[0]["done"]?.bool == true && list[1]["done"]?.bool == false)
        // Removed in Chronicles since: nothing changes
        try server.put(entry: 70, content: "<p>Priorities: 11/25/2026</p>", metadata: ["_taxonomyId": 9, "_customFields": [
            "priorities": [["id": "p1", "text": "Ship the deck", "done": false]]]])
        #expect(try await fixture.tool("edit_priorities").run(["action": "remove", "item": "mum", "explicit": true])
                == "\"Call Mum\" isn't on the priorities list any more; nothing was changed.")
        #expect(fields(server, 70)["priorities"]?.array?.count == 1)
        // The Today page's tick: by id too, and false when the item is gone
        let mum = PriorityList.Item(text: "Call Mum", done: false, id: "p2")
        #expect(try await fixture.writer.updatePriorities(entryID: 70) { items in
            guard let mumIndex = items.firstIndex(where: { $0.same(mum) }) else { return nil }
            var updatedItems = items; updatedItems[mumIndex].done = true; return updatedItems
        } == false)
    }

    @Test func theTodayDoseTickGoesByMedicationID() async throws {
        let server = try planServer()
        // A second medication whose name would make "vitamin d" ask "which one?"
        try server.put(entry: 41, content: "<p>Vitamin D3</p>", metadata: ["_taxonomyId": 4, "_customFields": [
            "medicationName": "Vitamin D3", "dosage": "", "frequency": "once_daily", "scheduleTimes": ["20:00"], "isActive": true]])
        let writes = Collector()
        let fixture = try await setup(server, writes: writes)
        let tool = try #require(fixture.tool("log_dose") as? LogDoseTool)
        try await tool.markTaken(medicationID: "41", time: "20:00")
        #expect(writes.items == ["Marked Vitamin D3 (20:00) taken."])
        let doseRecord = try #require(server.doses.values.compactMap { sealedDose in server.openDose(sealedDose["id"]!.string!) }.first)
        #expect(doseRecord["medicationPostId"]?.int == 41 && doseRecord["scheduledTime"]?.string == "20:00" && doseRecord["status"]?.string == "taken")
        // A time that isn't on its schedule, or a medication that isn't there, is an error, not a quiet nothing
        await #expect(throws: ChroniclesError.self) { try await tool.markTaken(medicationID: "41", time: "09:00") }
        await #expect(throws: ChroniclesError.self) { try await tool.markTaken(medicationID: "999", time: "08:00") }
    }

    @Test func undoChangeUndoesSmithsRecentChanges() async throws {
        let undone = Collector()
        var actionContext = ChroniclesActionContext(writer: { nil }, snapshot: { nil }, topicID: { _ in nil }, hiddenTopicIDs: { [] },
                                          estimateNutrients: { _, _, _ in nil }, didWrite: { _ in })
        let dentist = UUID()
        let flights = UUID()
        actionContext.recentChanges = { [(dentist, "Changed \"Dentist\": moved to Fri 27 Nov."), (flights, "Deleted the task \"Book flights\".")] }
        actionContext.undoChange = { id in undone.add(id.uuidString); return "Undid it." }
        let tool = UndoChangeTool(actionContext)
        #expect(try await tool.run(["explicit": false]).contains("Dentist"))
        #expect(undone.items.isEmpty)
        #expect(try await tool.run(["explicit": true]) == "Undid it.")
        #expect(try await tool.run(["change": "flights", "explicit": true]) == "Undid it.")
        #expect(undone.items == [dentist.uuidString, flights.uuidString])

        actionContext.recentChanges = { [] }
        #expect(try await UndoChangeTool(actionContext).run(["explicit": true]).hasPrefix("Nothing you changed"))
    }

    @Test func aFirstPrioritiesListIsCreated() async throws {
        let server = try planServer()
        server.entries[70] = nil
        let fixture = try await setup(server)
        #expect(try await fixture.tool("edit_priorities").run(["action": "done", "item": "x", "explicit": true]) == "The priorities list is empty.")
        let reply = try await fixture.tool("edit_priorities").run(["action": "add", "text": "Pay rent", "explicit": true])
        #expect(reply == "Started a priorities list: added \"Pay rent\" to the priorities.")
        let id = try #require(server.created.last)
        #expect(server.decrypt(id)?.0 == "<p>Priorities: 11/25/2026</p>")
        #expect(fields(server, id)["priorities"]?.array?.first?["text"]?.string == "Pay rent")
    }

    @Test func todayPageCheckboxesSave() async throws {
        let server = try planServer()
        let fixture = try await setup(server)
        try await fixture.writer.setTaskStatus(id: 11, status: "done")
        #expect(fields(server, 11)["isCompleted"]?.bool == true)
        try await fixture.writer.setTaskStatus(id: 11, status: "todo")
        #expect(fields(server, 11)["isCompleted"]?.bool == false)
        try await fixture.writer.updatePriorities(entryID: 70) { items in
            var updatedItems = items; updatedItems[1].done = true; return updatedItems + [.init(text: "Pay rent", done: false, id: "p3")]
        }
        let list = fields(server, 70)["priorities"]?.array ?? []
        #expect(list.map { $0["id"]?.string } == ["p1", "p2", "p3"] && list[1]["done"]?.bool == true)
    }

    @Test func winsAndTheOpenShoppingListAreReadAndSaved() async throws {
        let server = try planServer()
        try server.put(entry: 80, content: "<p>Wins: 11/25/2026</p><ul><li><p>Ran 5k</p></li></ul>", metadata: ["_taxonomyId": 11, "_customFields": [
            "wins": [["id": "w1", "text": "Ran 5k"], ["text": "no id"]]]])
        try server.put(entry: 90, content: "<p>Old list</p>", metadata: ["_taxonomyId": 12, "_customFields": [
            "items": [["id": "s0", "name": "Milk", "category": "dairy", "checked": true]]]])
        try server.put(entry: 91, content: "<p>Weekend shop</p>", metadata: ["_taxonomyId": 12, "_customFields": [
            "items": [["id": "s1", "name": "Eggs", "category": "dairy", "checked": false], ["id": "s2", "name": "Bread", "category": "bakery", "checked": true]],
            "notes": "CANARY-SHOPNOTE-3T"]])
        let fixture = try await setup(server)
        #expect(fixture.snapshot.wins?.items.map(\.text) == ["Ran 5k"])
        // Every active list, newest first; the old one has everything got
        try server.put(entry: 92, content: "<p>Hardware store</p>", metadata: ["_taxonomyId": 12, "_customFields": ["items": []]])
        let all = try await setup(server).snapshot.shoppingLists ?? []
        #expect(all.map(\.title).sorted() == ["Hardware store", "Weekend shop"])
        #expect(!all.contains { $0.entryID == "90" })
        #expect(fixture.snapshot.shoppingLists?.map(\.entryID) == ["91"])
        let overview = DayOverview.make(fixture.snapshot, today: "2026-11-25")
        #expect(overview.contextText().contains("Wins list (1):\n- Ran 5k"))
        #expect(try await WinsTool(snapshot: { fixture.snapshot }).run([:]) == "Wins list (1):\n- Ran 5k")
        // The key things for the guidance carry the wins, whole
        #expect(overview.keyThingsText()?.contains("- Wins: Ran 5k") == true)
        #expect(!(overview.keyThingsText() ?? "").contains("CANARY"))
        #expect(DayOverview.make(ChroniclesSnapshot(exportedAt: Date()), today: "2026-11-25").contextText().contains("Wins list: empty."))
        #expect(overview.contextText().contains("Shopping list (Weekend shop): still to get: Eggs"))
        #expect(!overview.contextText().contains("CANARY"))

        try await fixture.writer.updateWins(entryID: 80) { $0 + [.init(id: "w2", text: "Fixed the sink")] }
        #expect(server.decrypt(80)?.0 == "<p>Wins: 11/25/2026</p><ul><li><p>Ran 5k</p></li><li><p>Fixed the sink</p></li></ul>")
        try await fixture.writer.updateShopping(entryID: 91) { items in
            var updatedItems = items; updatedItems[0].checked = true; return updatedItems + [.init(id: "s3", name: "Apples")]
        }
        let items = fields(server, 91)["items"]?.array ?? []
        #expect(items.map { $0["id"]?.string } == ["s1", "s2", "s3"] && items[0]["checked"]?.bool == true)
        #expect(items[2]["category"]?.string == "other")
        #expect(fields(server, 91)["notes"]?.string == "CANARY-SHOPNOTE-3T")   // left as it was
        let shape = ChroniclesShapes.newWins([.init(id: "w9", text: "A & B")], day: "2026-11-25", topicID: 11)
        #expect(shape.content == "<p>Wins: 11/25/2026</p><ul><li><p>A &amp; B</p></li></ul>")
    }

    @Test func medicationsHabitsAndExerciseForToday() async throws {
        let server = try planServer()
        // Wed 25 Nov: the yoga routine runs Mon/Wed/Fri at 07:00 and 18:00; the swim only on Sundays
        try server.put(entry: 100, content: "<p>Morning yoga</p>", metadata: ["_taxonomyId": 13, "_customFields": [
            "routineName": "Morning yoga", "exerciseType": "yoga", "duration": "", "days": [1, 3, 5], "scheduleTimes": ["07:00", "18:00"],
            "items": [["id": "i1", "name": "Sun salutes", "amount": "10 min"], ["id": "i2", "name": "Stretch", "amount": "90 sec"]]]])
        try server.put(entry: 101, content: "<p>Swim</p>", metadata: ["_taxonomyId": 13, "_customFields": [
            "routineName": "Swim", "exerciseType": "swimming", "duration": "45", "days": [0], "scheduleTimes": ["08:00"]]])
        try server.put(entry: 102, content: "<p>Morning yoga · Yoga · 12 min</p>", metadata: ["_taxonomyId": 14, "_routineLink": "100|2026-11-25|07:00",
            "_customFields": ["exerciseType": "yoga", "notes": "CANARY-EXERCISENOTE-6U"]])
        let fixture = try await setup(server)
        let routine = try #require(fixture.snapshot.routines?.first { $0.id == "100" })
        #expect(routine.minutes == 12 && routine.itemIDs == ["i1", "i2"])
        let overview = DayOverview.make(fixture.snapshot, today: "2026-11-25")
        #expect(overview.exercise.map(\.key) == ["100|2026-11-25|07:00", "100|2026-11-25|18:00"])
        #expect(overview.exercise.map(\.done) == [true, false])
        #expect(overview.habits.map(\.name) == ["Exercise"] && overview.habits[0].count == 0 && !overview.habits[0].done)
        #expect(overview.doses.first?.medicationID == "40")
        #expect(overview.contextText().contains("Exercise today: 07:00 Morning yoga done; 18:00 Morning yoga not yet"))
        #expect(!overview.contextText().contains("CANARY"))

        // Ticking the evening session logs it the way Chronicles does
        let id = try await fixture.writer.logRoutineSession(routine, day: "2026-11-25", time: "18:00", exerciseTopicID: 14)
        let (content, metadata) = try #require(server.decrypt(id))
        #expect(content == "<p>Morning yoga · Yoga · 12 min</p>")
        #expect(metadata["_routineLink"]?.string == "100|2026-11-25|18:00" && metadata["_taxonomyId"]?.int == 14)
        let sessionFields = try #require(metadata["_customFields"])
        #expect(sessionFields["duration"]?.string == "12" && sessionFields["performedDate"]?.string == "2026-11-25" && sessionFields["performedTime"]?.string == "18:00")
        #expect(sessionFields["routineId"]?.int == 100 && sessionFields["routineItemsDone"]?.array?.compactMap(\.string) == ["i1", "i2"])
        #expect(ExportParser.amountMinutes("1 hr") == 60 && ExportParser.amountMinutes("90 sec") == 1.5 && ExportParser.amountMinutes("lots") == 0)
    }

    @Test func mediaIsReadWithItsNotes() async throws {
        let server = try planServer()
        try server.put(entry: 110, content: "<p>Piranesi</p>", metadata: ["_taxonomyId": 15, "_customFields": [
            "mediaTitle": "Piranesi", "mediaType": "book", "creator": "Susanna Clarke", "year": "2020", "genre": "Fantasy",
            "rating": 4.5, "shelf": "current", "progress": 60, "notes": "The statues chapter stayed with me.", "tags": ["book club"],
            "cover": ["dataUrl": "data:image/jpeg;base64,AAAA", "source": "openlibrary"]]])
        try server.put(entry: 111, content: "<p>Severance</p>", metadata: ["_taxonomyId": 15, "_customFields": [
            "mediaTitle": "Severance", "mediaType": "tv", "season": "Season 2", "shelf": "want", "rating": 0]])
        let fixture = try await setup(server)
        let media = fixture.snapshot.media ?? []
        #expect(media.map(\.title).sorted() == ["Piranesi", "Severance"])
        let snapshot = fixture.snapshot
        let reply = try await FindMediaTool { snapshot }.run(["shelf": "current"])
        #expect(reply.contains("- Piranesi (Book, by Susanna Clarke, 2020, Fantasy, Reading, 60% through, rated 4.5 of 5, tags: book club)"))
        #expect(reply.contains("Notes: The statues chapter stayed with me."))
        #expect(!reply.contains("base64") && !reply.contains("Severance"))
        #expect(try await FindMediaTool { snapshot }.run(["query": "statues"]).contains("Piranesi"))
        #expect(try await FindMediaTool { snapshot }.run(["type": "tv"]).contains("Severance (TV show, Season 2, Want to watch)"))
    }

    // MARK: events

    @Test func eventsMoveAndKeepTheirLength() async throws {
        let server = try planServer()
        let fixture = try await setup(server)
        let reply = try await fixture.tool("edit_event").run(["event": "dentist", "date": "2026-11-27", "start_time": "14:00", "end_time": "15:00", "explicit": true])
        #expect(reply == "Changed \"Dentist\": moved to Fri 27 Nov, starts 14:00, ends 15:00.")
        #expect(fields(server, 60)["startDate"]?.string == "2026-11-27" && fields(server, 60)["startTime"]?.string == "14:00")
        _ = try await fixture.tool("edit_event").run(["event": "conference", "date": "2026-12-08", "explicit": true])
        #expect(fields(server, 61)["startDate"]?.string == "2026-12-08" && fields(server, 61)["endDate"]?.string == "2026-12-10")
    }

    @Test func repeatingEventsAskAboutTheWholeSeries() async throws {
        let server = try planServer()
        let fixture = try await setup(server)
        let reply = try await fixture.tool("edit_event").run(["event": "team sync", "start_time": "10:00", "explicit": true])
        #expect(reply.hasPrefix("Not done.") && reply.contains("repeats"))
        #expect(fields(server, 62)["startTime"]?.string == "09:30")
        _ = try await fixture.tool("edit_event").run(["event": "team sync", "start_time": "10:00", "whole_series": true, "explicit": true])
        #expect(fields(server, 62)["startTime"]?.string == "10:00")
    }

    // MARK: tags

    @Test func tagRulesMatchChronicles() {
        #expect(EntryTags.clean("  big\n  trip ") == "big trip")
        #expect(EntryTags.clean(String(repeating: "x", count: 60)).count == 40)
        #expect(EntryTags.adding("TRAVEL", to: ["travel"]) == ["travel"])
        #expect(EntryTags.adding("x", to: (1...20).map(String.init)).count == 20)
        #expect(EntryTags.removing("Travel", from: ["travel", "work"]) == ["work"])
    }

    @Test func tagsStayPrivateWhenTheJournalIsntShared() {
        let records = [JournalRecord(id: "1", day: "2026-11-24", topicIDs: ["2"], fingerprint: "f", tags: ["travel"]),
                       JournalRecord(id: "2", day: "2026-11-25", topicIDs: ["6"], fingerprint: "f", tags: ["therapy"])]
        let topics = ["2": "Journal", "6": "Therapy notes"]
        #expect(TaggedEntry.visible(records, mode: .off, neverMention: [], topics: topics).isEmpty)
        let seen = TaggedEntry.visible(records, mode: .countsOnly, neverMention: ["6"], topics: topics)
        #expect(seen == [TaggedEntry(id: "1", day: "2026-11-24", topic: "Journal", tags: ["travel"])])
    }

    @Test func findTagsNeverShowsEntryText() async throws {
        let fixture = try await setup(try planServer())
        let records = fixture.journal.map { entry in JournalRecord(id: entry.id, day: entry.day, topicIDs: entry.topicIDs, fingerprint: "x", tags: entry.tags) }
        let visible = TaggedEntry.visible(records, mode: .general, neverMention: [], topics: fixture.snapshot.topics)
        let tool = FindTagsTool { visible }
        let all = try await tool.run([:])
        #expect(all.contains("Tags in use: ideas (1), Travel (1), work trip (1)"))
        let travel = try await tool.run(["tag": "travel"])
        #expect(travel.contains("Journal, id 21, tags: Travel, work trip"))
        for toolReply in [all, travel] {
            #expect(!toolReply.contains("CANARY") && !toolReply.contains("private words") && !toolReply.contains("landlord"))
        }
    }

    @Test func tagEntryAddsAndRemovesOnlyOnEntriesSmithMaySee() async throws {
        let server = try planServer()
        let fixture = try await setup(server)
        let reply = try await fixture.tool("tag_entry").run(["entry_id": "21", "add": ["Lisbon"], "remove": ["work trip"], "explicit": true])
        #expect(reply == "The Journal entry from Fri 20 Nov is now tagged: Travel, Lisbon.")
        #expect(fields(server, 21)["tags"]?.array?.compactMap(\.string) == ["Travel", "Lisbon"])
        // The journal text is untouched
        #expect(server.decrypt(21)?.0 == "<p>CANARY-TAGGED-JOURNAL-4Z private words</p>")
        // Not on the list Smith may see (here: sharing off), not changed
        let off = try await setup(server, tagged: [])
        #expect(try await off.tool("tag_entry").run(["entry_id": "21", "add": ["x"], "explicit": true]).hasPrefix("No entry with that id"))
        // A task isn't a tagged entry
        #expect(try await fixture.tool("tag_entry").run(["entry_id": "10", "add": ["x"], "explicit": true]).hasPrefix("No entry with that id"))
    }
}
