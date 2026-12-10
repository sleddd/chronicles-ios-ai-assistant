import Foundation
import Testing
@testable import SmithCore

@Suite struct StreamingTests {
    @Test func accumulatesBlocksAndRunsTools() async throws {
        struct Echo: LocalTool {
            var name: String { "echo" }
            var description: String { "echo" }
            var inputSchema: JSONValue { ["type": "object"] }
            func run(_ input: JSONValue) async throws -> String { "got \(input["x"]?.string ?? "")" }
        }
        let transport = RecordingTransport(replies: [
            SSE.toolCall(id: "t1", name: "echo", input: #"{"x": "hi"}"#),
            SSE.textReply("Done. All good."),
        ])
        let events = Collector()
        let turnResult = try await ChatRunner(transport: transport, tools: [Echo()]).run(
            ClaudeRequest(model: .opus, system: [SystemBlock("s")], messages: [["role": "user", "content": "go"]])
        ) { event in
            switch event {
            case .sentence(let sentence): events.add("say:" + sentence)
            case .working(let toolName): events.add("tool:" + toolName)
            case .lookedUp(let tool, let result): events.add("sent:\(tool)=\(result)")
            }
        }
        // The tool's answer is reported too ("what was sent")
        #expect(events.items == ["tool:echo", "sent:echo=got hi", "say:Done.", "say:All good."])
        #expect(turnResult.messages.count == 4) // user, assistant(tool_use), user(tool_result), assistant(text)
        #expect(turnResult.messages[2]["content"]?.array?.first?["content"]?.string == "got hi")
        // The thinking block is sent back unchanged, signature included.
        #expect(turnResult.messages[3]["content"]?.array?.first?["signature"]?.string == "sig")
        let second = try JSONValue.parse(Data(transport.bodies[1].utf8))
        #expect(second["fallbacks"]?.string == "default")
        #expect(second["thinking"]?["type"]?.string == "adaptive")
    }

    @Test func invalidToolInputIsNotRun() async throws {
        struct Boom: LocalTool {
            var name: String { "boom" }
            var description: String { "" }
            var inputSchema: JSONValue { ["type": "object"] }
            func run(_ input: JSONValue) async throws -> String { Issue.record("should not run"); return "" }
        }
        let transport = RecordingTransport(replies: [SSE.toolCall(id: "t1", name: "boom", input: #"{"x": "#), SSE.textReply("Ok then.")])
        let turnResult = try await ChatRunner(transport: transport, tools: [Boom()]).run(
            ClaudeRequest(model: .opus, system: [], messages: [["role": "user", "content": "go"]])) { _ in }
        #expect(turnResult.messages[2]["content"]?.array?.first?["is_error"]?.bool == true)
    }

    @Test func fallbackEchoDropsInternalBlocksBeforeBoundary() throws {
        var accumulator = StreamAccumulator()
        let blockStarts: [JSONValue] = [
            ["type": "content_block_start", "index": 0, "content_block": ["type": "thinking", "thinking": "", "signature": "a"]],
            ["type": "content_block_start", "index": 1, "content_block": ["type": "text", "text": "Partial "]],
            ["type": "content_block_start", "index": 2, "content_block": ["type": "fallback"]],
            ["type": "content_block_start", "index": 3, "content_block": ["type": "thinking", "thinking": "", "signature": "b"]],
            ["type": "content_block_start", "index": 4, "content_block": ["type": "text", "text": "rest."]],
        ]
        for blockStart in blockStarts { _ = try accumulator.consume(SSE.event(blockStart)) }
        #expect(accumulator.contentForEcho.map { $0["type"]?.string ?? "" } == ["text", "fallback", "thinking", "text"])
    }

    @Test func sentenceSplitter() {
        var splitter = SentenceSplitter()
        #expect(splitter.feed("Hello there. How ").isEmpty == false)
        #expect(splitter.feed("are you? I met Dr. Lee at 10.30 today") == ["How are you?"])
        #expect(splitter.flush() == ["I met Dr. Lee at 10.30 today"])
    }
}

@Suite struct ConcernAndFreshnessTests {
    @Test func concernsFromPatterns() async throws {
        let snapshot = try Fixture.parsed().snapshot
        let found = Concerns.find(in: snapshot, journal: [], today: Fixture.today, neverMention: [])
        #expect(found.contains { $0.id == "habit:501" && $0.note.contains("3 weeks") })
        #expect(found.contains { $0.area == .medication && $0.note.hasPrefix("2 medication doses") })
        #expect(found.contains { $0.id == "goal:202" }) // half marathon past its target
        #expect(!found.contains { $0.area == .deadlines }) // only 1 overdue task
    }

    @Test func concernsAtMostOnceAWeek() {
        let concern = Concern(id: "habit:1", area: .habits, note: "x")
        var settings = ConcernSettings()
        #expect(Concerns.raisable([concern], settings: settings, today: "2026-11-25").count == 1)
        settings.lastRaised["habit:1"] = "2026-11-20"
        #expect(Concerns.raisable([concern], settings: settings, today: "2026-11-25").isEmpty)
        #expect(Concerns.raisable([concern], settings: settings, today: "2026-11-27").count == 1)
        settings.dismissed["habit:1"] = "2026-11-27"
        #expect(Concerns.raisable([concern], settings: settings, today: "2026-11-28").isEmpty)
        settings = ConcernSettings(); settings.disabledAreas = [.habits]
        #expect(Concerns.raisable([concern], settings: settings, today: "2026-11-25").isEmpty)
    }

    @Test func freshnessNudges() {
        var settings = Freshness.Settings()
        let timeZone = Fixture.timeZone
        let yesterday = ISO8601DateFormatter().date(from: "2026-11-24T15:00:00Z")!
        let nudge = Freshness.nudge(settings: settings, today: "2026-11-25", exportedAt: yesterday, lastSync: nil,
                                    macHasNewer: false, installExpires: nil, isPad: false, timeZone: timeZone)
        #expect(nudge == .exportBehind(exportDay: "2026-11-24", days: 1))
        #expect(nudge?.line(today: "2026-11-25").hasPrefix("I notice you're a day behind on updates.") == true)
        #expect(PhraseGuard().findBanned(in: nudge!.line(today: "2026-11-25")).isEmpty)
        settings.lastNudgeDay = "2026-11-25"
        #expect(Freshness.nudge(settings: settings, today: "2026-11-25", exportedAt: yesterday, lastSync: nil,
                                macHasNewer: false, installExpires: nil, isPad: false, timeZone: timeZone) == nil)
        settings = Freshness.Settings(); settings.snoozedDay = "2026-11-25"
        #expect(Freshness.nudge(settings: settings, today: "2026-11-25", exportedAt: yesterday, lastSync: nil,
                                macHasNewer: false, installExpires: nil, isPad: false, timeZone: timeZone) == nil)
        let expires = ISO8601DateFormatter().date(from: "2026-11-27T15:00:00Z")!
        #expect(Freshness.nudge(settings: Freshness.Settings(), today: "2026-11-25", exportedAt: Fixture.now, lastSync: nil,
                                macHasNewer: false, installExpires: expires, isPad: true, timeZone: timeZone) == .installExpiring(on: "2026-11-27"))
    }
}

@Suite struct AboutYouTests {
    @Test func editsAreTheTruth() {
        var store = AboutYouStore()
        let fact = store.suggest([("Likes hiking", .likes)])[0]
        #expect(fact.confirmed && fact.source == .noticed)
        store.edit(fact.id, text: "Likes short hikes on Sunday mornings")
        #expect(store.facts[0].confirmed && store.facts[0].source == .editedByYou)
    }

    @Test func deleteAndUndo() {
        var store = AboutYouStore()
        let fact = store.remember("Drinks coffee after 2pm", category: .routines)
        let gone = store.delete(fact.id)!
        #expect(store.facts.isEmpty && store.tombstones.count == 1)
        store.undoDelete(gone)
        #expect(store.facts.count == 1 && store.tombstones.isEmpty)
    }

    @Test func sensitiveOnlyByExplicitRememberAndNothingFades() {
        var store = AboutYouStore()
        #expect(store.suggest([("Has a condition", .sensitive)]).isEmpty)
        store.remember("Has a condition", category: .sensitive)
        #expect(store.facts.count == 1)
        let old = Date(timeIntervalSinceNow: -61 * 86_400)
        _ = store.suggest([("Likes jazz", .likes)], at: old)
        store.keepAll()
        #expect(store.facts.map(\.text) == ["Has a condition", "Likes jazz"])
        store.paused = true
        #expect(store.suggest([("Likes tea", .likes)]).isEmpty)
    }

    @Test func wrapUpParsing() {
        // Only the summary: anything else the model sends back is ignored
        let wrapUp = WrapUp.parse(#"{"summary":" Talked about the launch. ","facts":[{"text":"Loves Sunday hikes","category":"likes"}]}"#)
        #expect(wrapUp == WrapUpResult(summary: "Talked about the launch."))
        #expect(WrapUp.parse("not json") == nil)
        let transcript = WrapUp.transcript([["role": "user", "content": "hi"],
                                   ["role": "assistant", "content": [["type": "thinking", "thinking": "secret"], ["type": "text", "text": "Hello."]]]])
        #expect(transcript == "Them: hi\nSam: Hello.")
    }
}

@Suite struct RepeatTests {
    /// Text and a tool call in one step, then the same answer again after the tool: said once.
    @Test func anAnswerWrittenAgainAfterAToolIsSaidOnce() async throws {
        struct Face: LocalTool {
            var name: String { "express" }
            var description: String { "face" }
            var inputSchema: JSONValue { ["type": "object"] }
            func run(_ input: JSONValue) async throws -> String { "Done." }
        }
        let first = Array(SSE.textReply("Hey! I'm doing well. How's your Sunday going?").dropLast(2))
            + [SSE.event(["type": "content_block_start", "index": 2, "content_block": ["type": "tool_use", "id": "t1", "name": "express", "input": [:]]]),
               SSE.event(["type": "content_block_delta", "index": 2, "delta": ["type": "input_json_delta", "partial_json": "{}"]]),
               SSE.event(["type": "content_block_stop", "index": 2]),
               SSE.event(["type": "message_delta", "delta": ["stop_reason": "tool_use"]]),
               SSE.event(["type": "message_stop"])]
        let transport = RecordingTransport(replies: [first, SSE.textReply("Hey! I'm doing well. How's your Sunday going? Anything fun planned?")])
        let said = Collector()
        let turnResult = try await ChatRunner(transport: transport, tools: [Face()]).run(
            ClaudeRequest(model: .opus, system: [], messages: [["role": "user", "content": "hey, how are you?"]])) { event in
            if case .sentence(let sentence) = event { said.add(sentence) }
        }
        #expect(said.items == ["Hey!", "I'm doing well.", "How's your Sunday going?", "Anything fun planned?"])
        #expect(turnResult.text == "Hey! I'm doing well. How's your Sunday going? Anything fun planned?")
    }
}
