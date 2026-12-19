import Foundation
import Testing
@testable import SmithCore

@Suite struct ReactToolTests {
    @Test func takesOneEmojiAndRefusesText() async throws {
        #expect(ReactTool.emoji("❤️") == "❤️")
        #expect(ReactTool.emoji("😂😂") == "😂")
        #expect(ReactTool.emoji("👍🏽") == "👍🏽")
        #expect(ReactTool.emoji("ok") == nil)
        #expect(ReactTool.emoji("1") == nil)

        final class Box: @unchecked Sendable { var value: String?? = .none }
        let box = Box()
        let tool = ReactTool { emoji in box.value = .some(emoji); return true }
        #expect(try await tool.run(["emoji": "❤️"]) == "Reacted with ❤️.")
        #expect(box.value == .some("❤️"))
        #expect(try await tool.run(["emoji": ""]) == "Reaction taken off.")
        #expect(box.value == .some(nil))
        #expect(try await tool.run(["emoji": "nice"]).hasPrefix("Not an emoji"))
    }
}

@Suite struct PromptReadoutTests {
    @Test func showsTheNoteFirstThenThePromptAndEveryToolInFull() {
        let text = PromptReadout.text(system: "You are Smith, my AI companion.", afterEachMessage: "Now: Friday",
                                      tools: [ReactTool { _ in true }, CurrentTimeTool()], webSearch: true)
        #expect(text.hasPrefix("WITH EACH MESSAGE\n\nNow: Friday\n\nSYSTEM PROMPT\n\nYou are Smith, my AI companion."))
        #expect(text.contains("TOOLS (3)"))
        #expect(text.contains("current_time\nThe current local date and time.\nInputs: none."))
        #expect(text.contains("react\nReact to their latest message with an emoji"))
        #expect(text.contains("- emoji (string, required): One emoji"))
        #expect(text.contains("web_search"))
    }
}

@Suite struct FreshReadTests {
    @Test func syncsFirstAndHeadsTheResultWithWhenItIsFrom() async throws {
        final class Order: @unchecked Sendable { var steps: [String] = [] }
        let order = Order()
        let tool = FreshRead(CurrentTimeTool()) { order.steps.append("sync"); return "Chronicles data as of today at 3:42 PM." }
        let reply = try await tool.run([:])
        #expect(order.steps == ["sync"])
        #expect(reply.hasPrefix("Chronicles data as of today at 3:42 PM.\n"))
        #expect(tool.name == "current_time" && tool.description == CurrentTimeTool().description)
    }
}

@Suite struct DeadlineFollowsTests {
    @Test func aMovedTaskTakesItsDeadlineAlong() {
        // Same gap kept: two days later, deadline two days later
        #expect(ChroniclesShapes.movedDeadline(from: "2026-12-05", to: "2026-12-07", deadline: "2026-12-05") == "2026-12-07")
        #expect(ChroniclesShapes.movedDeadline(from: "2026-12-05", to: "2026-12-03", deadline: "2026-12-08") == "2026-12-06")
        // A time on the deadline stays
        #expect(ChroniclesShapes.movedDeadline(from: "2026-12-05", to: "2026-12-06", deadline: "2026-12-05T17:00") == "2026-12-06T17:00")
        // Same day, no deadline, or a new day that isn't real: left alone
        #expect(ChroniclesShapes.movedDeadline(from: "2026-12-05", to: "2026-12-05", deadline: "2026-12-05") == nil)
        #expect(ChroniclesShapes.movedDeadline(from: "2026-12-05", to: "2026-12-07", deadline: nil) == nil)
        // No day before: the deadline moves only if the new day is after it
        #expect(ChroniclesShapes.movedDeadline(from: nil, to: "2026-12-09", deadline: "2026-12-05") == "2026-12-09")
        #expect(ChroniclesShapes.movedDeadline(from: nil, to: "2026-12-03", deadline: "2026-12-05") == nil)
    }

    @Test func editTaskMovesTheDeadlineUnlessOneIsGiven() {
        var content = "<p>Call the bank</p>"
        var metadata: [String: JSONValue] = ["_customFields": ["taskDescription": "Call the bank", "scheduledDate": "2026-12-05", "deadline": "2026-12-05"]]
        let touched = ChroniclesShapes.editTask(&content, &metadata, ["scheduledDate": "2026-12-08"])
        #expect(metadata["_customFields"]?["deadline"]?.string == "2026-12-08")
        #expect(touched.contains("deadline"))   // so Undo puts it back
        var secondMetadata: [String: JSONValue] = ["_customFields": ["scheduledDate": "2026-12-05", "deadline": "2026-12-05"]]
        ChroniclesShapes.editTask(&content, &secondMetadata, ["scheduledDate": "2026-12-08", "deadline": "2026-12-20"])
        #expect(secondMetadata["_customFields"]?["deadline"]?.string == "2026-12-20")
    }
}

@Suite struct DoseScheduleTests {
    let timeZone = TimeZone(identifier: "America/Los_Angeles")!
    func date(_ day: String, _ time: String) -> Date { DoseSchedule.date(day, time, { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone; return calendar }())! }

    func snapshot() -> ChroniclesSnapshot {
        var snapshot = ChroniclesSnapshot(exportedAt: Date())
        snapshot.medications = [
            Medication(id: "1", name: "Montelukast", dosage: "10 mg", frequency: "once_daily", scheduleTimes: ["08:00"], isActive: true),
            Medication(id: "2", name: "Vitamin D", dosage: "", frequency: "twice_daily", scheduleTimes: ["09:00", "21:00"], isActive: true),
            Medication(id: "3", name: "Ibuprofen", dosage: "", frequency: "as_needed", scheduleTimes: [], isActive: true),
            Medication(id: "4", name: "Old pill", dosage: "", frequency: "once_daily", scheduleTimes: ["07:00"], isActive: false),
        ]
        snapshot.doseLogs = [DoseLog(date: "2026-12-05", medicationID: "2", scheduledTime: "09:00", status: "taken", asNeeded: false)]
        return snapshot
    }

    @Test func missedIsPastTheGraceAndNotLogged() {
        // 8:20: Montelukast (8:00) is still within the half hour
        #expect(DoseSchedule.missed(snapshot(), now: date("2026-12-05", "08:20"), timeZone: timeZone).isEmpty)
        // 10:00: Montelukast missed; Vitamin D 9:00 was taken; as-needed and stopped ones never count
        let missed = DoseSchedule.missed(snapshot(), now: date("2026-12-05", "10:00"), timeZone: timeZone)
        #expect(missed.map(\.name) == ["Montelukast 10 mg"])
        #expect(DoseSchedule.note(missed) == "Medication doses past their time today and not logged in Chronicles: Montelukast 10 mg (due 8:00 AM).")
        #expect(DoseSchedule.note([]).hasPrefix("Medication doses due so far today are all logged"))
    }

    @Test func upcomingAreTheOnesStillAhead() {
        let upcoming = DoseSchedule.upcoming(snapshot(), now: date("2026-12-05", "10:00"), timeZone: timeZone)
        #expect(upcoming.map { dose in "\(dose.day) \(dose.time) \(dose.medication)" } == [
            "2026-12-05 21:00 Vitamin D", "2026-12-06 08:00 Montelukast", "2026-12-06 09:00 Vitamin D", "2026-12-06 21:00 Vitamin D",
        ])
    }
}

@Suite struct PrioritiesToolTests {
    @Test func readsTheDashboardListInOrder() async throws {
        var snapshot = ChroniclesSnapshot(exportedAt: Date())
        let empty = snapshot
        #expect(try await PrioritiesTool { empty }.run([:]).hasPrefix("No priorities list"))
        snapshot.priorities = PriorityList(day: "2026-12-05", items: [.init(text: "Finish the budget", done: true), .init(text: "Call Dana", done: false)])
        let filledSnapshot = snapshot
        let reply = try await PrioritiesTool { filledSnapshot }.run([:])
        #expect(reply == "Priorities list (2 items, 1 not done):\n1. Finish the budget (done)\n2. Call Dana")
    }
}

@Suite struct ExpressionTests {
    @Test func cuesBecomeFaces() {
        #expect(OrbExpression.fromCue("*laughs* That's great.") == .laugh)
        #expect(OrbExpression.fromCue("Well *winks* we'll see.") == .wink)
        #expect(OrbExpression.fromCue("*smiles warmly* Hi.") == .smile)
        #expect(OrbExpression.fromCue("*sighs* Long day.") == .frown)
        #expect(OrbExpression.fromCue("*gasps* No way!") == .surprised)
        #expect(OrbExpression.fromCue("No cue here.") == nil)
        #expect(OrbExpression.fromCue("*nods* Fine.") == .nod)
    }

    @Test func expressToolShowsTheFace() async throws {
        final class Box: @unchecked Sendable { var seen: OrbExpression? }
        let box = Box()
        let tool = ExpressTool { box.seen = $0 }
        #expect(try await tool.run(["expression": "wink"]) == "Showing: wink.")
        #expect(box.seen == .wink)
        #expect(try await tool.run(["expression": "dance"]) == "Not an expression.")
    }
}

@Suite struct SmithsMemoryTests {
    @Test func heFindsReshapesAndClearsHisNotes() {
        var store = AboutYouStore()
        let jazz = store.note("Loves jazz", category: .likes)!
        let mine = store.note("I enjoy talking about old films", category: .smith, section: "Things I enjoy")!
        // Found by its short id, or by its words
        #expect(store.find(AboutYouStore.shortID(jazz))?.id == jazz.id)
        #expect(store.find("[\(AboutYouStore.shortID(jazz))]")?.id == jazz.id)
        #expect(store.find("old films")?.id == mine.id)
        #expect(mine.aboutSmith && mine.sectionName == "Things I enjoy")
        // Older notes show under their kind's name until he gives them a section
        #expect(jazz.sectionName == "Likes")
        store.revise(jazz.id, text: "Loves jazz, especially Coltrane")
        store.move(jazz.id, section: "Music", aboutSmith: nil)
        #expect(store.facts.first { $0.id == jazz.id }?.text == "Loves jazz, especially Coltrane")
        #expect(store.facts.first { $0.id == jazz.id }?.sectionName == "Music")
        // A section renamed on every note in it
        _ = store.note("Plays the piano on Sundays", category: .aboutYou, section: "Music")
        #expect(store.renameSection("music", to: "Music and sound") == 2)
        // Removed (on every device), and it can be noted again
        store.delete(jazz.id)
        #expect(store.facts.allSatisfy { $0.id != jazz.id } && store.tombstones.contains { $0.id == jazz.id })
        #expect(store.note("Loves jazz, especially Coltrane", category: .likes) != nil)
    }

    @Test func muchTheSameIsFound() {
        var store = AboutYouStore()
        _ = store.note("Has a sister named Anna who lives in Portland", category: .people)
        #expect(!store.similar(to: "Sister Anna lives in Portland").isEmpty)
        #expect(!store.similar(to: "has a sister named anna who lives in portland.").isEmpty)
        #expect(store.similar(to: "Started a new job at the library").isEmpty)
        // The same news in other words, plurals and tenses, or with more detail, is already known
        _ = store.remember("Got new glasses", category: .aboutYou, section: nil)
        #expect(!store.similar(to: "They have new glasses with blue frames").isEmpty)
        #expect(!store.similar(to: "Getting used to the new glasses").isEmpty)
        #expect(!store.repeats(of: "got new glasses!").isEmpty)
        #expect(store.repeats(of: "Lost the new glasses on the bus").isEmpty)
        #expect(store.similar(to: "Bought a new laptop").isEmpty)
        // The end-of-conversation summary doesn't add what he already knows, in other words
        _ = store.note("Likes vivid orange and pink clouds at sunset", category: .likes)
        let before = store.facts.count
        let added = store.suggest([("Likes vivid orange-and-pink sunsets", .likes), ("Likes vivid orange and pink sunset clouds", .likes)])
        #expect(added.isEmpty && store.facts.count == before)
    }

    @Test func everyNoteIsKept() {
        var store = AboutYouStore()
        let old = Date().addingTimeInterval(-90 * 86_400)
        _ = store.note("Went to the dentist", category: .updates, at: old)
        _ = store.note("I like quiet mornings", category: .smith, at: old)
        #expect(store.facts.allSatisfy(\.confirmed) && store.facts.count == 2)
    }

    @Test func toolActionsReachTheHandler() async throws {
        final class Box: @unchecked Sendable { var last: String = "" }
        let box = Box()
        let tool = MemoryTool { action in
            switch action {
            case .search(let query): box.last = "search \(query.text) \(query.tags) \(query.subject?.rawValue ?? "-") \(query.state?.rawValue ?? "-")"
            case .read(let ids): box.last = "read \(ids)"
            case .create(let save):
                box.last = "create \(save.text) \(save.tags) \(save.metadata.subject?.rawValue ?? "-") \(save.metadata.evidence?.rawValue ?? "-") \(save.explicit) \(save.supersedes ?? "-") \(save.related)"
            case .update(let change): box.last = "update \(change.memoryID) \(change.text ?? "-") \(change.tags.map { "\($0)" } ?? "-") \(change.metadata.state?.rawValue ?? "-")"
            case .associate(let ids): box.last = "associate \(ids)"
            case .remove(let ids): box.last = "remove \(ids)"
            }
            return "ok"
        }
        _ = try await tool.run(["operation": "remove", "ids": ["a1b2c3d4", "e5f6a7b8"]])
        #expect(box.last == "remove [\"a1b2c3d4\", \"e5f6a7b8\"]")
        _ = try await tool.run(["operation": "search", "query": "rain", "tags": ["Weather", "weather"], "subject": "companion"])
        #expect(box.last == "search rain [\"weather\"] companion -")
        _ = try await tool.run(["operation": "read", "ids": ["a1b2c3d4"]])
        #expect(box.last == "read [\"a1b2c3d4\"]")
        _ = try await tool.run(["operation": "create", "content": "I like rain", "subject": "companion", "tags": ["preference"],
                                "supersedes": "e5f6a7b8", "related_ids": ["a1b2c3d4"]])
        #expect(box.last == "create I like rain [\"preference\"] companion observed false e5f6a7b8 [\"a1b2c3d4\"]")
        _ = try await tool.run(["operation": "create", "content": "Call me Alex", "explicit": true])
        #expect(box.last == "create Call me Alex [] - explicit true - []")
        _ = try await tool.run(["operation": "update", "ids": ["a1b2c3d4"], "state": "historical"])
        #expect(box.last == "update a1b2c3d4 - - historical")
        _ = try await tool.run(["operation": "associate", "ids": ["a1b2c3d4", "e5f6a7b8"]])
        #expect(box.last == "associate [\"a1b2c3d4\", \"e5f6a7b8\"]")
        #expect(try await tool.run(["operation": "update", "ids": ["a1b2c3d4"]]) == "Nothing to change given.")
        #expect(try await tool.run(["operation": "associate", "ids": ["a1b2c3d4"]]) == "Give two or more ids to associate.")
        #expect(try await tool.run(["operation": "create"]) == "No content given.")
    }
}


@Suite struct AsteriskTests {
    @Test func emphasisKeepsItsWordsAndCuesDoNot() {
        let shown = { (text: String) in Asterisks.map(text, cue: { _ in "" }, emphasis: { $0 }) }
        #expect(shown("I'll *keep* the ellipsis, then.") == "I'll keep the ellipsis, then.")
        #expect(shown("That was *so* good.") == "That was so good.")
        #expect(shown("*laughs* Fair point.") == " Fair point.")
        #expect(shown("Well *warmly* hello.") == "Well  hello.")
        #expect(Asterisks.isCue("clears throat") && Asterisks.isCue("whispers") && Asterisks.isCue("smiles softly"))
        #expect(!Asterisks.isCue("keep") && !Asterisks.isCue("really") && !Asterisks.isCue("noted"))
    }
}

@Suite struct ToolGroupTests {
    @Test func aTurnStartsWithFourToolsWhateverIsSaid() {
        let exposure = ToolExposure.forTurn(history: [], webSearchPossible: true)
        #expect(exposure.current == ToolGroups.always)
        #expect(exposure.current.isSuperset(of: ["discover_tools", "memory", "express", "react", "health_data", "load_skill", "catch_up"]))
        #expect(!exposure.webSearch)
    }

    @Test func onlyToolsUsedEarlierStayAndDiscoveryLoadsMore() async throws {
        let history: [JSONValue] = [["role": "assistant", "content": [["type": "tool_use", "id": "1", "name": "find_tasks", "input": [:]]]]]
        let exposure = ToolExposure.forTurn(history: history, webSearchPossible: false)
        #expect(exposure.contains("find_tasks") && !exposure.contains("plan_review") && !exposure.contains("medications"))
        let catalog = ["medications": "Their medications. More words.", "log_dose": "Logs a dose.", "weather": "The weather."]
        let discover = DiscoverToolsTool(exposure: exposure, catalog: catalog)
        // The description names namespaces, never tools; the directory names a namespace's tools without loading them
        #expect(discover.description.contains("- wellness: sleep, mood, hydration, meals, medications, habits and wins"))
        #expect(!discover.description.contains("log_dose") && !discover.description.contains("web search"))
        let directory = try await discover.run(["directory": "wellness"])
        #expect(directory == "wellness: medications (Their medications); log_dose (Logs a dose).")
        #expect(!exposure.contains("log_dose"))
        let reply = try await discover.run(["namespace": "wellness"])
        #expect(reply == "Loaded for this reply: log_dose, medications.")
        #expect(exposure.contains("medications") && exposure.contains("log_dose"))
        // Single tools, without the rest of their namespace
        _ = try await discover.run(["tools": ["weather", "web_search", "nonsense"]])
        #expect(exposure.contains("weather") && !exposure.contains("news") && !exposure.webSearch)
        #expect(try await discover.run(["tools": ["nonsense"]]) == "No tools called nonsense.")
        // Media can be looked up on the web, when web search can be used at all
        let withWeb = DiscoverToolsTool(exposure: ToolExposure(names: [], webSearchPossible: true), catalog: ["find_media": "Finds media."])
        #expect(withWeb.description.contains("- media: books, films, television and music, and looking them up on the web"))
        #expect(try await withWeb.run(["directory": "media"]).contains("web_search"))
        let noWeb = DiscoverToolsTool(exposure: ToolExposure(names: [], webSearchPossible: false), catalog: ["find_media": "Finds media."])
        #expect(noWeb.description.contains("- media: books, films, television and music\n"))
    }

    @Test func aToolStaysForTheNextReplyThenGoes() {
        func user(_ text: String) -> JSONValue { ["role": "user", "content": .string(text)] }
        func used(_ name: String, _ id: String) -> [JSONValue] {
            [["role": "assistant", "content": [["type": "tool_use", "id": .string(id), "name": .string(name), "input": [:]]]],
             ["role": "user", "content": [["type": "tool_result", "tool_use_id": .string(id), "content": "ok"]]],
             ["role": "assistant", "content": "Done."]]
        }
        // find_tasks answered the previous message: still loaded for this one
        var history = [user("What's on today?")] + used("find_tasks", "1") + [user("Mark the first one done")]
        #expect(ToolExposure.forTurn(history: history, webSearchPossible: false).contains("find_tasks"))
        // One message further on, it has gone
        history += [["role": "assistant", "content": "Done."], user("Thanks")]
        #expect(ToolExposure.forTurn(history: history, webSearchPossible: false).current == ToolGroups.always)
    }

    @Test func everyToolSitsInANamespace() {
        let actionContext = ChroniclesActionContext(writer: { nil }, snapshot: { nil }, topicID: { _ in nil }, hiddenTopicIDs: { [] },
                                          estimateNutrients: { _, _, _ in nil }, didWrite: { _ in })
        let names = ChroniclesActionTools.all(actionContext, userMessage: "").map(\.name)
        let placed = Set(ToolGroups.groups.flatMap(\.tools)).union(ToolGroups.always)
        #expect(Set(names).subtracting(placed).isEmpty, "\(Set(names).subtracting(placed))")
    }

    @Test func theRunnerOffersOnlyWhatIsExposed() {
        var runner = ChatRunner(transport: RecordingTransport(replies: []), tools: [CurrentTimeTool(), ReactTool { _ in true }])
        runner.exposure = ToolExposure(names: ["react"], webSearchPossible: false)
        #expect(runner.toolDefinitions(webSearch: true).compactMap { $0["name"]?.string } == ["react"])
    }
}
