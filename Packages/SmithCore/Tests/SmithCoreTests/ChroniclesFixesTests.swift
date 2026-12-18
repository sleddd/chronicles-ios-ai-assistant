import Foundation
import Testing
@testable import SmithCore

/// The Chronicles data layer's harder cases: a refresh that fails part way, an undo that
/// can only partly be done, names that match more than one thing, days that don't exist,
/// and what is kept from the model.
@Suite struct ChroniclesFixesTests {
    let now = ISO8601DateFormatter().date(from: "2026-11-25T14:00:00Z")!
    let timeZone = TimeZone(identifier: "UTC")!

    func unlocked(_ server: FakeChronicles) async throws -> (ChroniclesClient, ChroniclesSession) {
        let client = ChroniclesClient(transport: server)
        guard case .unlocked(let session) = try await client.signIn(email: FakeChronicles.email, password: FakeChronicles.password) else {
            Issue.record("expected unlock"); throw ChroniclesError.locked
        }
        return (client, session)
    }

    /// The tools over a snapshot read once (as the app holds it between refreshes).
    func actions(_ server: FakeChronicles, writes: Collector = Collector(),
                 userMessage: String = "I ate pizza for dinner last night.",
                 change: (inout ChroniclesActionContext) -> Void = { _ in }) async throws -> [LocalTool] {
        let (client, session) = try await unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        let snapshot = try await sync.refresh(now: now).snapshot
        let writer = ChroniclesWriter(client: client, session: session)
        var actionContext = ChroniclesActionContext(
            writer: { writer }, snapshot: { snapshot }, topicID: { await sync.topicID(named: $0) }, hiddenTopicIDs: { [6] },
            estimateNutrients: { _, _, _ in nil }, didWrite: { writes.add($0.summary) }, now: { self.now }, timeZone: timeZone)
        actionContext.medication = { await sync.medication($0) }
        actionContext.hasDoseLink = { await sync.hasDoseLink($0) }
        actionContext.doseLinkEntryID = { await sync.doseLinkEntryID($0) }
        change(&actionContext)
        return ChroniclesActionTools.all(actionContext, userMessage: userMessage)
    }

    func run(_ tools: [LocalTool], _ name: String, _ input: JSONValue) async throws -> String {
        try await tools.first { $0.name == name }!.run(input)
    }

    func fields(_ server: FakeChronicles, _ id: Int) -> JSONValue { server.decrypt(id)?.1["_customFields"] ?? [:] }

    // MARK: refresh

    @Test func aRefreshThatFailsPartWayLosesNothing() async throws {
        let server = try seededServer()
        let (client, session) = try await unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        #expect(try await sync.refresh(now: now).journal.map(\.id) == ["20"])

        // The journal entry is hidden from AI, and the refresh that would say so fails after the entries
        server.lock.withLock { server.hidden = [30, 20]; server.mode = "noDoses" }
        await #expect(throws: ChroniclesError.self) { try await sync.refresh(now: now) }
        // The next one still reports it gone, so its summary is dropped
        server.lock.withLock { server.mode = nil }
        let refreshResult = try await sync.refresh(now: now)
        #expect(refreshResult.removedJournalIDs == ["20"])
        #expect(!refreshResult.isFullLoad)
    }

    @Test func aFirstLoadThatFailsIsStillAFirstLoadNextTime() async throws {
        let server = try seededServer()
        let (client, session) = try await unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        server.lock.withLock { server.mode = "noDoses" }
        await #expect(throws: ChroniclesError.self) { try await sync.refresh(now: now) }
        server.lock.withLock { server.mode = nil }
        let refreshResult = try await sync.refresh(now: now)
        #expect(refreshResult.isFullLoad)
        #expect(refreshResult.journal.map(\.id) == ["20"])
        #expect(refreshResult.snapshot.tasks.map(\.title) == ["Finish launch deck"])
    }

    @Test func hidingAnEntryCountsAsAChange() async throws {
        let server = try seededServer()
        let (client, session) = try await unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        _ = try await sync.refresh(now: now)
        // The fake resends everything at the same cursor; move on so the feed is quiet
        server.lock.withLock { server.cursor = 2 }
        _ = try await sync.refresh(now: now)
        #expect(await sync.hasChanges() == false)
        server.lock.withLock { server.hidden = [30, 10] }
        #expect(await sync.hasChanges())
        // Told once; the refresh takes it from there
        _ = try await sync.refresh(now: now)
        #expect(await sync.hasChanges() == false)
    }

    @Test func aTopicIdSavedAsTextIsStillThatTopic() async throws {
        let server = try seededServer()
        try server.put(entry: 11, content: "<p>Water the plants</p>", metadata: ["_taxonomyId": "1", "_customFields": ["taskDescription": "Water the plants"]])
        let (client, session) = try await unlocked(server)
        let refreshResult = try await ChroniclesLiveSync(client: client, session: session).refresh(now: now)
        #expect(refreshResult.snapshot.tasks.map(\.title).sorted() == ["Finish launch deck", "Water the plants"])
        #expect(refreshResult.journal.map(\.id) == ["20"])
    }

    @Test func aCheckInMadeInChroniclesSinceIsFound() async throws {
        let server = try seededServer()
        let (client, session) = try await unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        _ = try await sync.refresh(now: now)
        #expect(await sync.wellnessEntryID(day: "2026-11-25") == nil)
        try server.lock.withLock {
            try server.put(entry: 70, content: "", metadata: ["_widgetType": "wellness-checkin", "_customFields": ["date": "2026-11-25", "moodScore": 4]])
        }
        #expect(await sync.wellnessEntryID(day: "2026-11-25") == 70)
    }

    // MARK: undo

    @Test func anUndoOfSeveralPartsDoesWhatItCanAndSaysWhatItCouldNot() async throws {
        let server = try seededServer()
        let (client, session) = try await unlocked(server)
        let writer = ChroniclesWriter(client: client, session: session)
        _ = try await writer.updateEntry(id: 10) { _, metadata in ChroniclesShapes.setTaskStatus(&metadata, to: "done") }
        // Undone last first: the missing entry fails, and the task is still put back
        let action = UndoAction.all([.restoreFields(id: 10, fields: ["isCompleted": false]), .deleteEntry(id: 987_654)])
        do {
            try await writer.undo(action)
            Issue.record("expected the undo to say what it couldn't do")
        } catch let incomplete as UndoIncomplete {
            #expect(incomplete.undone == 1)
            #expect(incomplete.failed == [.deleteEntry(id: 987_654)])
            #expect(incomplete.errorDescription?.contains("1 of 2") == true)
        }
        #expect(fields(server, 10)["isCompleted"]?.bool == false)
    }

    // MARK: names and ids

    @Test func twoTasksWithTheSameTitleAreAskedAbout() async throws {
        let server = try seededServer()
        try server.put(entry: 11, content: "<p>Finish launch deck</p>", metadata: ["_taxonomyId": 1, "_customFields": ["taskDescription": "Finish launch deck", "isCompleted": false]])
        let tools = try await actions(server)
        let asked = try await run(tools, "set_task_status", ["task": "Finish launch deck", "status": "done", "explicit": true])
        #expect(asked.hasPrefix("Which one?"))
        #expect(fields(server, 10)["isCompleted"]?.bool == false && fields(server, 11)["isCompleted"]?.bool == false)
        #expect(try await run(tools, "delete_task", ["task": "finish launch deck", "explicit": true]).hasPrefix("Which one?"))
        // By id there is no doubt
        _ = try await run(tools, "set_task_status", ["task_id": "11", "status": "done", "explicit": true])
        #expect(fields(server, 11)["isCompleted"]?.bool == true && fields(server, 10)["isCompleted"]?.bool == false)
    }

    @Test func twoEventsWithTheSameTitleAreAskedAboutAndAnIdSettlesIt() async throws {
        let server = try seededServer()
        try server.put(entry: 80, content: "<p>Check-up</p>", metadata: ["_taxonomyId": 8, "_customFields": ["eventName": "Check-up", "startDate": "2026-11-27"]])
        try server.put(entry: 81, content: "<p>Check-up</p>", metadata: ["_taxonomyId": 8, "_customFields": ["eventName": "Check-up", "startDate": "2026-12-04"]])
        let tools = try await actions(server)
        let asked = try await run(tools, "edit_event", ["event": "Check-up", "date": "2026-11-30", "explicit": true])
        #expect(asked.hasPrefix("Which one?") && asked.contains("id 80") && asked.contains("id 81"))
        _ = try await run(tools, "edit_event", ["event_id": "81", "date": "2026-12-07", "explicit": true])
        #expect(fields(server, 81)["startDate"]?.string == "2026-12-07")
        #expect(fields(server, 80)["startDate"]?.string == "2026-11-27")
    }

    // MARK: days and times

    @Test func onlyRealDaysAreDays() {
        #expect(Day.isReal("2026-02-28") && Day.isReal("2028-02-29"))
        for bad in ["2026-02-30", "2026-04-31", "2027-02-29", "2026-1-5", "2026-01--5", "2026-01-05T10:00", "", "20260105"] {
            #expect(!Day.isReal(bad), "\(bad)")
            #expect(validDay(bad) == nil)
        }
        #expect(normalTime("7:30") == "07:30" && normalTime("07:30") == "07:30")
        for bad in ["25:99", "24:00", "7:3", "ab:cd", "-1:30", "+1:30"] { #expect(normalTime(bad) == nil, "\(bad)") }
    }

    @Test func aDayThatDoesNotExistIsNeverSaved() async throws {
        let server = try seededServer()
        let tools = try await actions(server)
        #expect(try await run(tools, "edit_task", ["task": "launch deck", "date": "2026-02-30", "explicit": true]).contains("must be YYYY-MM-DD"))
        #expect(try await run(tools, "check_habit", ["habit": "exercise", "day": "2026-1-5", "explicit": true]).contains("real date"))
        #expect(try await run(tools, "update_wellness", ["mood": 4, "day": "2026-04-31", "explicit": true]).contains("real date"))
        #expect(try await run(tools, "add_task", ["title": "Order paint", "deadline": "2026-13-01", "explicit": true]).contains("real date"))
        #expect(!server.calls.contains { $0.hasPrefix("PUT") || $0.hasPrefix("POST /api/entries") })
    }

    @Test func aNewTaskIsCheckedLikeAnEditedOne() async throws {
        let server = try seededServer()
        let tools = try await actions(server)
        #expect(try await run(tools, "add_task", ["title": "Order paint", "time": "25:99", "explicit": true]).contains("HH:MM"))
        #expect(server.created.isEmpty)
        // A time with no day takes today; a priority that isn't one is left out
        _ = try await run(tools, "add_task", ["title": "Order paint", "time": "9:15", "priority": "enormous", "explicit": true])
        let customFields = fields(server, try #require(server.created.last))
        #expect(customFields["scheduledTime"]?.string == "09:15" && customFields["scheduledDate"]?.string == "2026-11-25" && customFields["priority"]?.string == "none")
    }

    /// A book, film, show or music goes into the Media journal shaped as Chronicles' own form
    /// saves it when requested, with a real kind and no duplicate on the same shelf.
    @Test func mediaIsAddedOnce() async throws {
        let server = try seededServer()
        let tools = try await actions(server, userMessage: "Add the book Piranesi to my Media journal.")
        #expect(try await run(tools, "add_media", ["title": "Piranesi", "type": "podcast"]).contains("type must be"))
        #expect(server.created.isEmpty)
        let said = try await run(tools, "add_media", ["title": "Piranesi", "type": "book", "creator": "Susanna Clarke", "year": "2020",
                                                      "shelf": "done", "rating": 4.6, "explicit": true])
        #expect(said.contains("Added the book"))
        let id = try #require(server.created.last)
        let customFields = fields(server, id)
        #expect(customFields["mediaTitle"]?.string == "Piranesi" && customFields["mediaType"]?.string == "book" && customFields["creator"]?.string == "Susanna Clarke")
        #expect(customFields["shelf"]?.string == "done" && customFields["rating"]?.double == 4.5 && customFields["progress"]?.int == 100 && customFields["year"]?.string == "2020")
        #expect(server.decrypt(id)?.1["_taxonomyId"]?.int == 15)
        #expect(server.decrypt(id)?.0 == "<p>Piranesi</p>")
    }

    /// Confirmed meals and ordinary wellness fields can still be recorded.
    @Test func whatComesUpInConversationIsSavedAtOnce() async throws {
        let server = try seededServer()
        let tools = try await actions(server)
        #expect(try await run(tools, "log_meal", ["description": "pizza", "meal_type": "dinner", "day": "2026-11-24", "source": "I ate pizza for dinner last night.", "explicit": true]).contains("Logged pizza for dinner on"))
        let meal = fields(server, try #require(server.created.last))
        #expect(meal["consumedDate"]?.string == "2026-11-24")
        #expect(try await run(tools, "log_meal", ["description": "cake", "day": "2026-11-26", "explicit": true]).contains("hasn't come yet"))
        // No card today: nothing is made (Smith never makes a wellness card), and Sam is told so
        let createdBefore = server.created.count
        #expect(try await run(tools, "update_wellness", ["sleep_hours": 6.5]).contains("no wellness card for today"))
        #expect(server.created.count == createdBefore)
        // A card they started: it is filled in
        let today = Day.key(for: now, in: timeZone)
        try server.put(entry: 700, content: "", metadata: ["_widgetType": "wellness-checkin", "_customFields": ["date": .string(today), "sleepHours": 0]])
        // (Found the way the app finds it: the day's card among the entries)
        let withCard = try await actions(server) { context in context.wellnessEntryID = { day in day == today ? 700 : nil } }
        #expect(try await run(withCard, "update_wellness", ["sleep_hours": 6.5]).contains("slept 6.5h"))
        #expect(fields(server, 700)["sleepHours"]?.double == 6.5)
    }

    @Test func casualFoodTalkNeverChangesMediaOrEatingRating() async throws {
        let server = try seededServer()
        let plans = "I’m thinking of having pizza for dinner."
        let tools = try await actions(server, userMessage: plans)
        #expect(try await run(tools, "add_media", ["title": "pizza", "type": "book"]).hasPrefix("Not done."))

        for message in ["Yes, I ate.", "I ate just right today.", "Please log that I did not eat too much."] {
            let tools = try await actions(server, userMessage: message)
            let rating = message.contains("too much") ? "too_much" : "just_right"
            #expect(try await run(tools, "update_wellness", ["eating": .string(rating)]).hasPrefix("Not done."))
        }
        #expect(server.created.isEmpty)

        let requested = try await actions(server, userMessage: "Please log that I ate just right today.")
        #expect(try await run(requested, "update_wellness", ["eating": "just_right"]).contains("ate just right"))
    }

    /// Moving something to another shelf changes only what was said, and Undo puts back just that.
    @Test func mediaMovesShelfAndUndoesJustThat() async throws {
        let server = try seededServer()
        try server.put(entry: 60, content: "<p>Piranesi</p>", metadata: ["_taxonomyId": 15, "_customFields": [
            "mediaTitle": "Piranesi", "mediaType": "book", "creator": "Susanna Clarke", "shelf": "current", "progress": 40,
            "rating": 0, "notes": "Odd and lovely"]])
        let writes = Collector()
        let tools = try await actions(server, writes: writes, userMessage: "Mark Piranesi as read in my Media journal.")
        #expect(try await run(tools, "update_media", ["title": "piranesi", "shelf": "done", "rating": 5, "add_notes": "The statues", "explicit": true]).contains("Read"))
        var customFields = fields(server, 60)
        #expect(customFields["shelf"]?.string == "done" && customFields["progress"]?.int == 100 && customFields["rating"]?.double == 5)
        #expect(customFields["notes"]?.string == "Odd and lovely\nThe statues" && customFields["creator"]?.string == "Susanna Clarke")
        #expect(try await run(tools, "update_media", ["title": "Dune"]).contains("add_media"))
        let (client, session) = try await unlocked(server)
        try await ChroniclesWriter(client: client, session: session).undo(.restoreFields(id: 60, fields: [
            "shelf": "current", "progress": 40, "rating": 0, "notes": "Odd and lovely"]))
        customFields = fields(server, 60)
        #expect(customFields["shelf"]?.string == "current" && customFields["progress"]?.int == 40)
    }

    /// A recipe is saved in Chronicles' shape, only when asked, and not twice.
    @Test func recipesAreSavedInChroniclesShape() async throws {
        let server = try seededServer()
        let input: JSONValue = ["name": "Lentil soup", "servings": 4, "prep_minutes": 10, "cook_minutes": 30, "category": "dinner",
                                "ingredients": [["amount": "1 cup", "name": "red lentils"], ["name": "salt"]],
                                "steps": ["Rinse the lentils.", "Simmer for 30 minutes."], "explicit": false]
        var tools = try await actions(server)
        #expect(try await run(tools, "add_recipe", input).contains("explicit was false"))
        var explicitInput = input.object!; explicitInput["explicit"] = true
        #expect(try await run(tools, "add_recipe", .object(explicitInput)).contains("2 ingredients"))
        let id = try #require(server.created.last)
        let customFields = fields(server, id)
        #expect(server.decrypt(id)?.0 == "<p>Lentil soup</p>" && server.decrypt(id)?.1["_taxonomyId"]?.int == 19)
        #expect(customFields["recipeName"]?.string == "Lentil soup" && customFields["servings"]?.string == "4" && customFields["cookTime"]?.string == "30")
        #expect(customFields["ingredients"]?.array?.first?["amount"]?.string == "1 cup" && customFields["steps"]?.array?.count == 2)
        tools = try await actions(server)
        #expect(try await run(tools, "add_recipe", .object(explicitInput)).contains("already in their Recipes"))
        #expect(try await run(tools, "update_recipe", ["recipe": "lentil", "add_ingredients": [["name": "cumin"]], "explicit": true]).contains("Updated"))
        #expect(fields(server, id)["ingredients"]?.array?.count == 3)
    }

    /// Items go on the open shopping list; something still to get isn't added twice.
    @Test func shoppingItemsGoOnTheOpenList() async throws {
        let server = try seededServer()
        try server.put(entry: 70, content: "<p>Weekend shop</p>", metadata: ["_taxonomyId": 12, "_customFields": [
            "items": [["id": "a", "name": "Eggs", "category": "dairy", "checked": false]], "notes": "", "linkedRecipeIds": []]])
        let tools = try await actions(server)
        let reply = try await run(tools, "add_to_shopping_list", ["items": [["name": "eggs"], ["name": "Lemons", "category": "produce"]], "explicit": true])
        #expect(reply.contains("Added Lemons to Weekend shop") && reply.contains("already there: eggs"))
        #expect(fields(server, 70)["items"]?.array?.count == 2)
    }

    @Test func aTimeWithNoDayNeverTakesADeadlineBeingCleared() async throws {
        let server = try seededServer()
        try server.put(entry: 11, content: "<p>Renew the pass</p>", metadata: ["_taxonomyId": 1, "_customFields": ["taskDescription": "Renew the pass", "deadline": "2026-12-10"]])
        let tools = try await actions(server)
        _ = try await run(tools, "edit_task", ["task": "renew pass", "deadline": "none", "time": "10:00", "explicit": true])
        #expect(fields(server, 11)["scheduledDate"]?.string == "2026-11-25")
        #expect(fields(server, 11)["deadline"]?.string == "")
        // No day and a time at once can't both be done
        #expect(try await run(tools, "edit_task", ["task": "renew pass", "date": "none", "time": "09:00", "explicit": true]).contains("needs a day"))
    }

    @Test func aTimeWithNoDayTakesTheDeadlineChroniclesHasNow() async throws {
        let server = try seededServer()
        try server.put(entry: 11, content: "<p>Renew the pass</p>", metadata: ["_taxonomyId": 1, "_customFields": ["taskDescription": "Renew the pass"]])
        let tools = try await actions(server)
        // A deadline added in Chronicles after Smith last read the task
        try server.lock.withLock {
            try server.put(entry: 11, content: "<p>Renew the pass</p>", metadata: ["_taxonomyId": 1, "_customFields": ["taskDescription": "Renew the pass", "deadline": "2026-12-10"]])
        }
        _ = try await run(tools, "edit_task", ["task": "renew pass", "time": "10:00", "explicit": true])
        #expect(fields(server, 11)["scheduledDate"]?.string == "2026-12-10")
    }

    // MARK: habits

    @Test func aHabitLogKeptFromAIIsNeverSavedOver() async throws {
        let server = try seededServer()
        let tools = try await actions(server) { $0.hiddenFeatures = { ["habits"] } }
        #expect(try await run(tools, "check_habit", ["habit": "exercise", "explicit": true]).contains("keep habits from AI"))
        #expect(!server.calls.contains("PUT /api/settings"))

        // The writer's own check, from the account's sealed choices as they are now
        let (client, session) = try await unlocked(server)
        server.settings["aiPrivacySealed"] = try ChroniclesCrypto.sealSetting(key: "aiPrivacySealed", value: ["hiddenFeatures": ["habits"]], masterKey: server.masterKey)
        let writer = ChroniclesWriter(client: client, session: session)
        await #expect(throws: ChroniclesError.self) { try await writer.checkHabit(habitID: 50, day: "2026-11-25") }
        #expect(!server.calls.contains("PUT /api/settings"))
    }

    @Test func aLogThatDoesNotComeBackIsNotStartedAfresh() async throws {
        let server = try seededServer()
        let tools = try await actions(server)   // the habit has check-ins in what Smith holds
        server.lock.withLock { server.settings["habitLog"] = nil }
        await #expect(throws: ChroniclesError.self) { try await run(tools, "check_habit", ["habit": "exercise", "explicit": true]) }
        #expect(server.settings["habitLog"] == nil)
    }

    // MARK: blockers

    @Test func aBlockerThatWasNotAddedIsNotClaimed() async throws {
        let server = try seededServer()
        let tools = try await actions(server)
        // Added in Chronicles since Smith last looked
        try server.lock.withLock {
            try server.put(entry: 10, content: "<p>Finish launch deck</p>", metadata: ["_taxonomyId": 1, "_customFields": [
                "taskDescription": "Finish launch deck", "blockers": [["id": "b1", "note": "waiting on the figures"]]]])
        }
        let reply = try await run(tools, "task_blockers", ["task": "launch deck", "action": "add", "note": "Waiting on the figures", "explicit": true])
        #expect(reply.contains("already blocking") && reply.contains("nothing was changed"))
    }

    // MARK: doses

    @Test func twoDosesInOneAnswerTickTwoTimes() async throws {
        let server = try seededServer()
        try server.put(entry: 41, content: "<p>Iron</p>", metadata: ["_taxonomyId": 4, "_customFields": [
            "medicationName": "Iron", "dosage": "1 tablet", "frequency": "twice_daily", "scheduleTimes": ["08:00", "20:00"], "isActive": true]])
        let tools = try await actions(server)   // the same snapshot for both calls
        #expect(try await run(tools, "log_dose", ["medication": "iron", "status": "taken", "explicit": true]) == "Marked Iron (08:00) taken.")
        #expect(try await run(tools, "log_dose", ["medication": "iron", "status": "taken", "explicit": true]) == "Marked Iron (20:00) taken.")
        #expect(try await run(tools, "log_dose", ["medication": "iron", "status": "taken", "explicit": true]).contains("already ticked"))
    }

    @Test func aDoseSkippedAfterAllLosesItsMealsRow() async throws {
        let server = try seededServer()
        let tools = try await actions(server)
        _ = try await run(tools, "log_dose", ["medication": "vitamin d", "status": "taken", "explicit": true])
        let row = try #require(server.created.last)
        #expect(server.decrypt(row)?.1["_doseLink"]?.string == "40|2026-11-25|08:00")
        _ = try await run(tools, "log_dose", ["medication": "vitamin d", "status": "skipped", "time": "08:00", "explicit": true])
        #expect(server.entries[row] == nil)
    }

    // MARK: kept from the model

    @Test func aPrivateBillIsNeverNamed() async throws {
        let server = try seededServer()
        let other = "7d1e2a90-3b44-4f0a-8c11-5e6f7a8b9c0d"
        let sealed = try ChroniclesCrypto.sealRecord(kind: "bills", id: other, record: [
            "name": "Rent storage unit", "kind": "bill", "amountCents": 5000, "frequency": "monthly", "dueDate": "2026-01-20", "status": "active", "payments": []], key: server.masterKey)
        server.bills[other] = ["id": .string(other), "payload": .string(sealed.payload), "iv": .string(sealed.iv)]
        let rent = "0b5c8f4e-8a51-4c3f-9d55-3a1f7c2e9b10"
        let writes = Collector()
        let tools = try await actions(server, writes: writes) { $0.privateBillIDs = { [rent] } }

        let which = try await run(tools, "mark_bill_paid", ["bill": "rent due", "explicit": true])
        #expect(which == "Which one? Rent storage unit, a bill they keep private.")
        let ask = try await run(tools, "mark_bill_paid", ["bill": "Rent", "explicit": false])
        #expect(!ask.contains("Rent") && ask.contains("that bill"))
        let done = try await run(tools, "mark_bill_paid", ["bill": "Rent", "explicit": true])
        #expect(done == "A bill marked paid for Thu 26 Nov.")
        #expect(writes.items == [done])
        #expect(server.openBill(rent)?["payments"]?.array?.count == 1)
    }

    @Test func nothingNewGoesIntoATopicKeptFromAI() async throws {
        let server = try seededServer()
        let tools = try await actions(server) { $0.hiddenTopicIDs = { [1, 9] } }
        #expect(try await run(tools, "add_task", ["title": "Order paint", "explicit": true]).contains("keep tasks from AI"))
        #expect(try await run(tools, "edit_priorities", ["action": "add", "text": "Rest", "explicit": true]).contains("keep Priorities from AI"))
        #expect(server.created.isEmpty)
    }

    @Test func aNoteTooLongToSaveIsRefusedWhole() async throws {
        let server = try seededServer()
        let tools = try await actions(server)
        let reply = try await run(tools, "save_note", ["text": .string(String(repeating: "a", count: SaveNoteTool.maxText + 1)), "topic": "Idea", "explicit": true])
        #expect(reply.contains("too long"))
        #expect(server.created.isEmpty)
    }

    // MARK: Smith's records and what is read from a file

    @Test func savingOneOfSmithsEntriesAgainKeepsWhatElseIsOnIt() async throws {
        let server = try seededServer()
        let id = UUID()
        try server.put(entry: 60, content: "<p>Likes tea</p>", metadata: ["_taxonomyId": 7, "_customFields": [
            "smithKind": "fact", "smithId": .string(id.uuidString), "confirmed": false, "tags": ["keep"]]])
        let (client, session) = try await unlocked(server)
        let fact = Fact(id: id, text: "Likes green tea", category: .aboutYou, source: .addedByYou, confirmed: true, at: now)
        try await ChroniclesWriter(client: client, session: session).updateSmithRecord(entryID: 60, .fact(fact), topicID: 7)
        let customFields = fields(server, 60)
        // An untagged older note keeps the tags on the entry and adds the one for its kind
        #expect(customFields["tags"]?.array?.compactMap(\.string) == ["keep", "background"])
        #expect(customFields["confirmed"]?.bool == true && customFields["smithId"]?.string == id.uuidString)
        #expect(server.decrypt(60)?.0 == "<p>Likes green tea</p>")
        // A note with tags of its own: they are its tags (a tag removed in Smith goes)
        var tagged = fact; tagged.tags = ["preference", "tea"]
        try await ChroniclesWriter(client: client, session: session).updateSmithRecord(entryID: 60, .fact(tagged), topicID: 7)
        #expect(fields(server, 60)["tags"]?.array?.compactMap(\.string) == ["preference", "tea"])
    }

    @Test func namesFromAFileAreCapped() throws {
        let long = String(repeating: "x", count: 5000)
        let exportJSON: JSONValue = ["app": "chronicles", "kind": "full-export", "version": 1, "exportedAt": "2026-11-25T14:00:00.000Z",
                              "topics": [["id": 1, "name": "Task"]],
                              "entries": [["id": 1, "content": "", "createdAt": "2026-11-20T10:00:00.000Z",
                                           "metadata": ["_taxonomyId": 1, "_customFields": ["taskDescription": .string(long), "taskType": .string(long)]]]]]
        let task = try #require(try ExportParser.parse(exportJSON, now: now).snapshot.tasks.first)
        #expect(task.title.count == ExportParser.maxName)
        #expect(task.taskType?.count == ExportParser.maxName)
    }

    @Test func aBlockerSavedWithItsTaskIdAsTextIsKept() {
        let list = TaskBlocker.list(from: [["id": "a", "taskId": "12"], ["id": "b", "taskId": 13]])
        #expect(list.map(\.taskID) == ["12", "13"])
    }
}
