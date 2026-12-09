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
        let tool = ReactTool { e in box.value = .some(e); return true }
        #expect(try await tool.run(["emoji": "❤️"]) == "Reacted with ❤️.")
        #expect(box.value == .some("❤️"))
        #expect(try await tool.run(["emoji": ""]) == "Reaction taken off.")
        #expect(box.value == .some(nil))
        #expect(try await tool.run(["emoji": "nice"]).hasPrefix("Not an emoji"))
    }
}

@Suite struct PromptReadoutTests {
    @Test func showsThePromptTheNoteAndEveryToolInFull() {
        let text = PromptReadout.text(system: "You are Smith, my AI companion.", afterEachMessage: "Now: Friday",
                                      tools: [ReactTool { _ in true }, CurrentTimeTool()], webSearch: true)
        #expect(text.hasPrefix("You are Smith, my AI companion.\n\nADDED AFTER EACH MESSAGE\n\nNow: Friday"))
        #expect(text.contains("TOOLS (3)"))
        #expect(text.contains("current_time\nThe current local date and time.\nInputs: none."))
        #expect(text.contains("react\nPuts an emoji reaction"))
        #expect(text.contains("- emoji (string, required): One emoji"))
        #expect(text.contains("web_search"))
    }
}

@Suite struct FreshReadTests {
    @Test func syncsFirstAndHeadsTheResultWithWhenItIsFrom() async throws {
        final class Order: @unchecked Sendable { var steps: [String] = [] }
        let order = Order()
        let tool = FreshRead(CurrentTimeTool()) { order.steps.append("sync"); return "Chronicles data as of today at 3:42 PM." }
        let out = try await tool.run([:])
        #expect(order.steps == ["sync"])
        #expect(out.hasPrefix("Chronicles data as of today at 3:42 PM.\n"))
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
        var meta: [String: JSONValue] = ["_customFields": ["taskDescription": "Call the bank", "scheduledDate": "2026-12-05", "deadline": "2026-12-05"]]
        let touched = ChroniclesShapes.editTask(&content, &meta, ["scheduledDate": "2026-12-08"])
        #expect(meta["_customFields"]?["deadline"]?.string == "2026-12-08")
        #expect(touched.contains("deadline"))   // so Undo puts it back
        var meta2: [String: JSONValue] = ["_customFields": ["scheduledDate": "2026-12-05", "deadline": "2026-12-05"]]
        ChroniclesShapes.editTask(&content, &meta2, ["scheduledDate": "2026-12-08", "deadline": "2026-12-20"])
        #expect(meta2["_customFields"]?["deadline"]?.string == "2026-12-20")
    }
}

@Suite struct DoseScheduleTests {
    let tz = TimeZone(identifier: "America/Los_Angeles")!
    func at(_ day: String, _ time: String) -> Date { DoseSchedule.date(day, time, { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c }())! }

    func snap() -> ChroniclesSnapshot {
        var s = ChroniclesSnapshot(exportedAt: Date())
        s.medications = [
            Medication(id: "1", name: "Montelukast", dosage: "10 mg", frequency: "once_daily", scheduleTimes: ["08:00"], isActive: true),
            Medication(id: "2", name: "Vitamin D", dosage: "", frequency: "twice_daily", scheduleTimes: ["09:00", "21:00"], isActive: true),
            Medication(id: "3", name: "Ibuprofen", dosage: "", frequency: "as_needed", scheduleTimes: [], isActive: true),
            Medication(id: "4", name: "Old pill", dosage: "", frequency: "once_daily", scheduleTimes: ["07:00"], isActive: false),
        ]
        s.doseLogs = [DoseLog(date: "2026-12-05", medicationID: "2", scheduledTime: "09:00", status: "taken", asNeeded: false)]
        return s
    }

    @Test func missedIsPastTheGraceAndNotLogged() {
        // 8:20: Montelukast (8:00) is still within the half hour
        #expect(DoseSchedule.missed(snap(), now: at("2026-12-05", "08:20"), timeZone: tz).isEmpty)
        // 10:00: Montelukast missed; Vitamin D 9:00 was taken; as-needed and stopped ones never count
        let missed = DoseSchedule.missed(snap(), now: at("2026-12-05", "10:00"), timeZone: tz)
        #expect(missed.map(\.name) == ["Montelukast 10 mg"])
        #expect(DoseSchedule.note(missed) == "Medication doses past their time today and not logged in Chronicles: Montelukast 10 mg (due 8:00 AM).")
        #expect(DoseSchedule.note([]).hasPrefix("Medication doses due so far today are all logged"))
    }

    @Test func upcomingAreTheOnesStillAhead() {
        let up = DoseSchedule.upcoming(snap(), now: at("2026-12-05", "10:00"), timeZone: tz)
        #expect(up.map { "\($0.day) \($0.time) \($0.medication)" } == [
            "2026-12-05 21:00 Vitamin D", "2026-12-06 08:00 Montelukast", "2026-12-06 09:00 Vitamin D", "2026-12-06 21:00 Vitamin D",
        ])
    }
}

@Suite struct PrioritiesToolTests {
    @Test func readsTheDashboardListInOrder() async throws {
        var s = ChroniclesSnapshot(exportedAt: Date())
        let empty = s
        #expect(try await PrioritiesTool { empty }.run([:]).hasPrefix("No priorities list"))
        s.priorities = PriorityList(day: "2026-12-05", items: [.init(text: "Finish the budget", done: true), .init(text: "Call Dana", done: false)])
        let snap = s
        let out = try await PrioritiesTool { snap }.run([:])
        #expect(out == "Priorities list (2 items, 1 not done):\n1. Finish the budget (done)\n2. Call Dana")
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
        var a = AboutYouStore()
        let jazz = a.note("Loves jazz", category: .likes)!
        let mine = a.note("I enjoy talking about old films", category: .smith, section: "Things I enjoy")!
        // Found by its short id, or by its words
        #expect(a.find(AboutYouStore.shortID(jazz))?.id == jazz.id)
        #expect(a.find("[\(AboutYouStore.shortID(jazz))]")?.id == jazz.id)
        #expect(a.find("old films")?.id == mine.id)
        #expect(mine.aboutSmith && mine.sectionName == "Things I enjoy")
        // Older notes show under their kind's name until he gives them a section
        #expect(jazz.sectionName == "Likes")
        a.revise(jazz.id, text: "Loves jazz, especially Coltrane")
        a.move(jazz.id, section: "Music", aboutSmith: nil)
        #expect(a.facts.first { $0.id == jazz.id }?.text == "Loves jazz, especially Coltrane")
        #expect(a.facts.first { $0.id == jazz.id }?.sectionName == "Music")
        // A section renamed on every note in it
        _ = a.note("Plays the piano on Sundays", category: .aboutYou, section: "Music")
        #expect(a.renameSection("music", to: "Music and sound") == 2)
        // Removed (on every device), and it can be noted again
        a.delete(jazz.id)
        #expect(a.facts.allSatisfy { $0.id != jazz.id } && a.tombstones.contains { $0.id == jazz.id })
        #expect(a.note("Loves jazz, especially Coltrane", category: .likes) != nil)
    }

    @Test func muchTheSameIsFound() {
        var a = AboutYouStore()
        _ = a.note("Has a sister named Anna who lives in Portland", category: .people)
        #expect(!a.similar(to: "Sister Anna lives in Portland").isEmpty)
        #expect(!a.similar(to: "has a sister named anna who lives in portland.").isEmpty)
        #expect(a.similar(to: "Started a new job at the library").isEmpty)
        // The same news in other words, plurals and tenses, or with more detail, is already known
        _ = a.remember("Got new glasses", category: .aboutYou, section: nil)
        #expect(!a.similar(to: "They have new glasses with blue frames").isEmpty)
        #expect(!a.similar(to: "Getting used to the new glasses").isEmpty)
        #expect(!a.repeats(of: "got new glasses!").isEmpty)
        #expect(a.repeats(of: "Lost the new glasses on the bus").isEmpty)
        #expect(a.similar(to: "Bought a new laptop").isEmpty)
        // The end-of-conversation summary doesn't add what he already knows, in other words
        _ = a.note("Likes vivid orange and pink clouds at sunset", category: .likes)
        let before = a.facts.count
        let added = a.suggest([("Likes vivid orange-and-pink sunsets", .likes), ("Likes vivid orange and pink sunset clouds", .likes)])
        #expect(added.isEmpty && a.facts.count == before)
    }

    @Test func everyNoteIsKept() {
        var a = AboutYouStore()
        let old = Date().addingTimeInterval(-90 * 86_400)
        _ = a.note("Went to the dentist", category: .updates, at: old)
        _ = a.note("I like quiet mornings", category: .smith, at: old)
        #expect(a.facts.allSatisfy(\.confirmed) && a.facts.count == 2)
    }

    @Test func toolActionsReachTheHandler() async throws {
        final class Box: @unchecked Sendable { var last: String = "" }
        let box = Box()
        let tool = MemoryTool { action in
            switch action {
            case .search(let q): box.last = "search \(q.text) \(q.tags) \(q.subject?.rawValue ?? "-") \(q.state?.rawValue ?? "-")"
            case .read(let ids): box.last = "read \(ids)"
            case .create(let save):
                box.last = "create \(save.text) \(save.tags) \(save.metadata.subject?.rawValue ?? "-") \(save.metadata.evidence?.rawValue ?? "-") \(save.explicit) \(save.supersedes ?? "-") \(save.related)"
            case .update(let c): box.last = "update \(c.ref) \(c.text ?? "-") \(c.tags.map { "\($0)" } ?? "-") \(c.metadata.state?.rawValue ?? "-")"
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
        let shown = { (s: String) in Asterisks.map(s, cue: { _ in "" }, emphasis: { $0 }) }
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
        let ex = ToolExposure.forTurn(history: [], webSearchPossible: true)
        #expect(ex.current == ["discover_tools", "memory", "express", "react"])
        #expect(!ex.webSearch)
    }

    @Test func onlyToolsUsedEarlierStayAndDiscoveryLoadsMore() async throws {
        let history: [JSONValue] = [["role": "assistant", "content": [["type": "tool_use", "id": "1", "name": "find_tasks", "input": [:]]]]]
        let ex = ToolExposure.forTurn(history: history, webSearchPossible: false)
        #expect(ex.contains("find_tasks") && !ex.contains("plan_review") && !ex.contains("medications"))
        let catalog = ["medications": "Their medications. More words.", "log_dose": "Logs a dose.", "weather": "The weather."]
        let discover = DiscoverToolsTool(exposure: ex, catalog: catalog)
        // The description names namespaces, never tools; the directory names a namespace's tools without loading them
        #expect(discover.description.contains("- wellness: sleep, mood, hydration, meals, medications and habits"))
        #expect(!discover.description.contains("log_dose") && !discover.description.contains("web search"))
        let directory = try await discover.run(["directory": "wellness"])
        #expect(directory == "wellness: medications (Their medications); log_dose (Logs a dose).")
        #expect(!ex.contains("log_dose"))
        let out = try await discover.run(["namespace": "wellness"])
        #expect(out == "Loaded for this reply: log_dose, medications.")
        #expect(ex.contains("medications") && ex.contains("log_dose"))
        // Single tools, without the rest of their namespace
        _ = try await discover.run(["tools": ["weather", "web_search", "nonsense"]])
        #expect(ex.contains("weather") && !ex.contains("news") && !ex.webSearch)
        #expect(try await discover.run(["tools": ["nonsense"]]) == "No tools called nonsense.")
        // Media can be looked up on the web, when web search can be used at all
        let withWeb = DiscoverToolsTool(exposure: ToolExposure(names: [], webSearchPossible: true), catalog: ["find_media": "Finds media."])
        #expect(withWeb.description.contains("- media: books, films, television and music, and looking them up on the web"))
        #expect(try await withWeb.run(["directory": "media"]).contains("web_search"))
        let noWeb = DiscoverToolsTool(exposure: ToolExposure(names: [], webSearchPossible: false), catalog: ["find_media": "Finds media."])
        #expect(noWeb.description.contains("- media: books, films, television and music\n"))
    }

    @Test func aToolStaysForTheNextReplyThenGoes() {
        func user(_ t: String) -> JSONValue { ["role": "user", "content": .string(t)] }
        func used(_ name: String, _ id: String) -> [JSONValue] {
            [["role": "assistant", "content": [["type": "tool_use", "id": .string(id), "name": .string(name), "input": [:]]]],
             ["role": "user", "content": [["type": "tool_result", "tool_use_id": .string(id), "content": "ok"]]],
             ["role": "assistant", "content": "Done."]]
        }
        // find_tasks answered the previous message: still loaded for this one
        var h = [user("What's on today?")] + used("find_tasks", "1") + [user("Mark the first one done")]
        #expect(ToolExposure.forTurn(history: h, webSearchPossible: false).contains("find_tasks"))
        // One message further on, it has gone
        h += [["role": "assistant", "content": "Done."], user("Thanks")]
        #expect(ToolExposure.forTurn(history: h, webSearchPossible: false).current == ToolGroups.always)
    }

    @Test func everyToolSitsInANamespace() {
        let ctx = ChroniclesActionContext(writer: { nil }, snapshot: { nil }, topicID: { _ in nil }, hiddenTopicIDs: { [] },
                                          estimateNutrients: { _, _, _ in nil }, didWrite: { _ in })
        let names = ChroniclesActionTools.all(ctx, userMessage: "").map(\.name)
        let placed = Set(ToolGroups.groups.flatMap(\.tools)).union(ToolGroups.always)
        #expect(Set(names).subtracting(placed).isEmpty, "\(Set(names).subtracting(placed))")
    }

    @Test func theRunnerOffersOnlyWhatIsExposed() {
        var r = ChatRunner(transport: RecordingTransport(replies: []), tools: [CurrentTimeTool(), ReactTool { _ in true }])
        r.exposure = ToolExposure(names: ["react"], webSearchPossible: false)
        #expect(r.toolDefinitions(webSearch: true).compactMap { $0["name"]?.string } == ["react"])
    }
}
