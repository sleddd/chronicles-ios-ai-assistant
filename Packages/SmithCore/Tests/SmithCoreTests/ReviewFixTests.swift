import Foundation
import Testing
@testable import SmithCore

/// Replies with scripted events, then fails every request after `failAfter`.
final class FailingTransport: ClaudeTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [[SSEEvent]]
    private var _bodies: [String] = []
    let error: any Error

    init(replies: [[SSEEvent]], then error: any Error) { self.replies = replies; self.error = error }

    var bodies: [String] { lock.withLock { _bodies } }

    func stream(_ request: ClaudeRequest) -> AsyncThrowingStream<SSEEvent, Error> {
        let next: [SSEEvent]? = lock.withLock {
            _bodies.append(request.body.jsonText)
            return replies.isEmpty ? nil : replies.removeFirst()
        }
        return AsyncThrowingStream { continuation in
            guard let next else { continuation.finish(throwing: self.error); return }
            for event in next { continuation.yield(event) }
            continuation.finish()
        }
    }
}

private struct Note: LocalTool {
    let ran: Counter
    var writes = true
    var name: String { "note" }
    var description: String { "" }
    var inputSchema: JSONValue { ["type": "object"] }
    var changesData: Bool { writes }
    func run(_ input: JSONValue) async throws -> String { ran.bump(); return "saved" }
}

private func ask(_ text: String = "go") -> ClaudeRequest {
    ClaudeRequest(model: .opus, system: [SystemBlock("s")], messages: [["role": "user", "content": .string(text)]])
}

private func stop(_ reason: String, text: String? = nil) -> [SSEEvent] {
    var events = [SSE.event(["type": "message_start", "message": ["model": "claude-opus-5-5"]])]
    if let text {
        events += [SSE.event(["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]]),
                SSE.event(["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": .string(text)]]),
                SSE.event(["type": "content_block_stop", "index": 0])]
    }
    return events + [SSE.event(["type": "message_delta", "delta": ["stop_reason": .string(reason)]]), SSE.event(["type": "message_stop"])]
}

private let webSearch: [SSEEvent] = [
    SSE.event(["type": "message_start", "message": ["model": "claude-opus-5-5"]]),
    SSE.event(["type": "content_block_start", "index": 0, "content_block": ["type": "server_tool_use", "id": "s1", "name": "web_search", "input": ["query": "q"]]]),
    SSE.event(["type": "content_block_stop", "index": 0]),
    SSE.event(["type": "content_block_start", "index": 1, "content_block": ["type": "web_search_tool_result", "tool_use_id": "s1", "content": []]]),
    SSE.event(["type": "content_block_stop", "index": 1]),
    SSE.event(["type": "content_block_start", "index": 2, "content_block": ["type": "text", "text": ""]]),
    SSE.event(["type": "content_block_delta", "index": 2, "delta": ["type": "text_delta", "text": "Found it."]]),
    SSE.event(["type": "content_block_stop", "index": 2]),
    SSE.event(["type": "message_delta", "delta": ["stop_reason": "end_turn"]]),
    SSE.event(["type": "message_stop"]),
]

@Suite struct ChatLoopFixTests {
    @Test func aTurnThatFailsAfterItsToolsRanKeepsWhatTheyDid() async throws {
        let ran = Counter()
        let transport = FailingTransport(replies: [SSE.toolCall(id: "t1", name: "note", input: "{}")], then: ClaudeError.api("The line dropped."))
        do {
            _ = try await ChatRunner(transport: transport, tools: [Note(ran: ran)]).run(ask()) { _ in }
            Issue.record("should have failed")
        } catch let failure as ChatTurnFailure {
            #expect(ran.value == 1)
            #expect(failure.changedData)
            #expect(failure.localizedDescription == "The line dropped.")
            // user, assistant(tool_use), user(tool_result), then closed so the next message can follow
            #expect(failure.messages.count == 4)
            #expect(failure.messages[2]["content"]?.array?.first?["content"]?.string == "saved")
            #expect(failure.messages[3]["role"]?.string == "assistant")
        }
    }

    @Test func aTurnThatFailsBeforeAnyToolRanFailsPlainly() async {
        let transport = FailingTransport(replies: [], then: ClaudeError.api("No."))
        await #expect(throws: ClaudeError.api("No.")) {
            _ = try await ChatRunner(transport: transport, tools: []).run(ask()) { _ in }
        }
    }

    @Test func aStoppedSummaryIsNotHandedBackHalfWritten() async {
        let transport = RecordingTransport(replies: [SSE.textReply("Half of")])
        let task = Task { try await ChatRunner(transport: transport, tools: []).complete(ask()) }
        task.cancel()
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
    }

    @Test func toolsAreNotRunOnceTheTurnIsStopped() async {
        let ran = Counter()
        let transport = RecordingTransport(replies: [SSE.toolCall(id: "t1", name: "note", input: "{}")])
        let task = Task { try await ChatRunner(transport: transport, tools: [Note(ran: ran)]).run(ask()) { _ in } }
        task.cancel()
        _ = await task.result
        #expect(ran.value == 0)
    }

    @Test func aCutOffAnswerCanBeRefusedWhole() async throws {
        let transport = RecordingTransport(replies: [stop("max_tokens", text: "{\"harmful\": tr"), stop("max_tokens", text: "part")])
        let runner = ChatRunner(transport: transport, tools: [])
        await #expect(throws: ClaudeError.self) { _ = try await runner.complete(ask(), whole: true) }
        #expect(try await runner.complete(ask()) == "part")
    }

    @Test func aDeclinedMessageIsNotSentAgain() async throws {
        let transport = RecordingTransport(replies: [stop("refusal")])
        var request = ask("first")
        request.messages += [["role": "assistant", "content": "Earlier answer."], ["role": "user", "content": "the declined one"],
                             ["role": "system", "content": "a note from the app"]]
        let turnResult = try await ChatRunner(transport: transport, tools: []).run(request) { _ in }
        #expect(turnResult.text == ChatRunner.declinedLine)
        #expect(turnResult.messages.count == 4)
        #expect(turnResult.messages[2]["content"]?.string == ChatRunner.declinedMessageNote)
        #expect(turnResult.messages[3]["content"]?.string == ChatRunner.declinedLine)
        #expect(!turnResult.messages.contains { $0["content"]?.string == "the declined one" })
    }

    @Test func tooManyRoundsEndsWithAPlainLineAndAValidHistory() async throws {
        let ran = Counter()
        let transport = RecordingTransport(replies: [SSE.toolCall(id: "t1", name: "note", input: "{}"), SSE.toolCall(id: "t2", name: "note", input: "{}")])
        var runner = ChatRunner(transport: transport, tools: [Note(ran: ran, writes: false)])
        runner.maxRounds = 2
        let said = Collector()
        let turnResult = try await runner.run(ask()) { if case .sentence(let sentence) = $0 { said.add(sentence) } }
        #expect(ran.value == 2)
        #expect(said.items.last == ChatRunner.stoppedLine)
        #expect(turnResult.messages.last?["role"]?.string == "assistant")
        #expect(turnResult.messages.count == 6)
    }

    @Test func anEmptyAnswerIsNotKeptAsAnEmptyTurn() async throws {
        let transport = RecordingTransport(replies: [stop("end_turn")])
        let turnResult = try await ChatRunner(transport: transport, tools: []).run(ask()) { _ in }
        #expect(turnResult.messages.last?["content"]?.array?.isEmpty == false)
    }

    @Test func afterReadingTheWebNothingChangesUntilTheySayYes() async throws {
        let ran = Counter()
        let tools: [LocalTool] = [Note(ran: ran)]
        // The turn that searched
        let first = try await ChatRunner(transport: RecordingTransport(replies: [webSearch]), tools: tools).run(ask()) { _ in }
        #expect(first.readTheWeb)

        // A later turn that isn't a go-ahead: the write waits, and the gate stays
        let second = try await ChatRunner(transport: RecordingTransport(replies: [SSE.toolCall(id: "t1", name: "note", input: "{}"), SSE.textReply("Shall I?")]),
                                          tools: tools).run(ask("thanks"), readTheWeb: first.readTheWeb, personSaidYes: GoAhead.isYes("thanks")) { _ in }
        #expect(ran.value == 0)
        #expect(second.readTheWeb && !second.changedData)

        // Their own yes: done, and the gate is answered for
        let third = try await ChatRunner(transport: RecordingTransport(replies: [SSE.toolCall(id: "t2", name: "note", input: "{}"), SSE.textReply("Done.")]),
                                         tools: tools).run(ask("yes, go ahead"), readTheWeb: second.readTheWeb, personSaidYes: GoAhead.isYes("yes, go ahead")) { _ in }
        #expect(ran.value == 1)
        #expect(third.changedData && !third.readTheWeb)
    }

    @Test func aGoAheadIsAShortPlainYes() {
        for yes in ["Yes", "yes please", "Go ahead.", "ok do it", "Sure, that’s right"] { #expect(GoAhead.isYes(yes), "\(yes)") }
        for notAYes in ["thanks", "no", "yes but not that one", "ok wait", "What did it say?", "Sure. Actually, don't."] { #expect(!GoAhead.isYes(notAYes), "\(notAYes)") }
    }

    @Test func chatAndToolContinuationBothOmitCacheControls() async throws {
        let transport = FailingTransport(
            replies: [SSE.toolCall(id: "t1", name: "note", input: "{}"), SSE.textReply("Saved.")],
            then: ClaudeError.api("Unexpected extra request.")
        )
        _ = try await ChatRunner(transport: transport, tools: [Note(ran: Counter())]).run(ask()) { _ in }
        #expect(transport.bodies.count == 2)
        for body in transport.bodies {
            #expect(!body.contains("cache_control"))
        }
    }

    @Test func streamedTextIsJoinedOntoItsBlock() throws {
        var accumulator = StreamAccumulator()
        let events: [JSONValue] = [
            ["type": "content_block_start", "index": 0, "content_block": ["type": "thinking", "thinking": ""]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "thinking_delta", "thinking": "a"]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "thinking_delta", "thinking": "b"]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "signature_delta", "signature": "sig"]],
            ["type": "content_block_start", "index": 1, "content_block": ["type": "text", "text": "Hel"]],
            ["type": "content_block_delta", "index": 1, "delta": ["type": "text_delta", "text": "lo "]],
            ["type": "content_block_delta", "index": 1, "delta": ["type": "text_delta", "text": "there."]],
        ]
        for event in events { _ = try accumulator.consume(SSE.event(event)) }
        #expect(accumulator.text == "Hello there.")
        #expect(accumulator.content[0]["thinking"]?.string == "ab" && accumulator.content[0]["signature"]?.string == "sig")
        #expect(accumulator.blocks[1]?["text"]?.string == "Hello there.")
    }
}

@Suite struct RequestLogFixTests {
    private func exchange(asked: String? = nil, answered: String) -> LoggedExchange {
        var tap = RequestLogTap(ClaudeRequest(model: .opus, system: [], messages: []))
        if let asked { tap.asked(model: asked) }
        tap.consume(SSEEvent(event: "message_start", data: #"{"type":"message_start","message":{"model":"\#(answered)"}}"#))
        return tap.exchange
    }

    @Test func anotherProvidersOwnModelIsNotASwitch() {
        #expect(!exchange(asked: "some-model", answered: "some-model").switchedModel)
        #expect(!exchange(asked: "some-model", answered: "some-model-2026-01-01").switchedModel)
        #expect(!exchange(answered: "claude-opus-5-5").switchedModel)
        #expect(exchange(asked: "some-model", answered: "other-model").switchedModel)
        // Before the fix every request to another provider looked like one, compared to the Claude model
        #expect(exchange(answered: "some-model").switchedModel)
    }

    @Test func nothingIsRecordedWhileClosed() {
        let log = RequestLog(limit: 5)
        log.isEnabled = true
        let saved = Counter()
        log.onChange = { _ in saved.bump() }
        log.isOpen = false
        log.record(exchange(answered: "m"))
        #expect(log.exchanges.isEmpty && saved.value == 0)
        log.isOpen = true
        log.record(exchange(answered: "m"))
        #expect(log.exchanges.count == 1 && saved.value == 1)
    }
}

@Suite struct SafetyFixTests {
    @Test func aPauseEndsWhenItsTimeComes() {
        let aiGuard = AIGuard()
        let now = Date()
        aiGuard.setUnavailable("Paused.", until: now.addingTimeInterval(60))
        #expect(aiGuard.unavailable(now: now) == "Paused.")
        #expect(aiGuard.unavailable(now: now.addingTimeInterval(61)) == nil)
        // With no end it stays until changed
        aiGuard.unavailable = "Off."
        #expect(aiGuard.unavailable(now: now.addingTimeInterval(1_000_000)) == "Off.")
        aiGuard.unavailable = nil
        #expect(aiGuard.unavailable == nil)
    }

    @Test func theEndOfALongReplyIsScreenedToo() {
        let filler = String(repeating: "word ", count: 5000)   // 25,000 characters
        let prompt = ChatSafety.replyReviewPrompt(reply: filler + "THE-LAST-LINE", lastUser: "hello")
        #expect(prompt.contains("THE-LAST-LINE"))
        // And of the message being rated
        let transcript = ChatSafety.classifierTranscript([(user: true, text: filler + "THE-LAST-LINE")])
        #expect(transcript.contains("THE-LAST-LINE"))
        // Something far longer keeps its start and its end
        let clipped = ChatSafety.clipped("START" + String(repeating: "x", count: 500) + "END", to: 100)
        #expect(clipped.hasPrefix("START") && clipped.hasSuffix("END") && clipped.count < 200)
    }

    @Test func housekeepingRequestsAreOffTheRefusalLadder() {
        #expect(!WrapUp.request(for: [["role": "user", "content": "hi"]], model: .opus).countsRefusals)
        #expect(!LetterRules.checkRequest(letter: "A letter.", rules: ["Short"], model: .opus).countsRefusals)
    }
}

@Suite struct LetterFixTests {
    @Test func contractionsAndOrdinaryWordsAreNotDetails() {
        for text in ["I didn't, wouldn't, couldn't, doesn't, wasn't, haven't.", "They’re sure we’ve said it, and it wouldn’t matter.",
                     "Sometimes, right then, I simply stopped."] {
            #expect(LetterMemory.details(in: text).isEmpty, "\(text): \(LetterMemory.details(in: text))")
        }
        #expect(LetterMemory.details(in: "The garden's gate and the lighthouse.").keys.sorted() == ["garden", "gate", "lighthouse"])
        // Two letters that share only ordinary words put nothing off limits
        let review = LetterMemory.review(letters: ["I couldn't sleep, and sometimes that doesn't matter.", "It wouldn't matter; sometimes I couldn't say."],
                                    facts: [], context: nil, theirMessage: nil)
        #expect(review.offLimits.isEmpty)
    }

    @Test func theNameSignedOnEveryLetterIsNotARepeatedDetail() {
        let letters = ["The harbour was grey this morning.\n\nYours,\nSmith", "I walked the long road back.\n\nYours,\nSmith"]
        let review = LetterMemory.review(letters: letters, facts: [], context: nil, theirMessage: nil)
        #expect(!review.offLimitStems.contains("smith"))
        #expect(LetterMemory.repeats(in: "A new thought entirely.\n\nYours,\nSmith", review: review).isEmpty)
    }

    @Test func aNameThatIsAlsoAWordIsOnlyCaughtAsAName() {
        // The ordinary words are left alone
        let ordinary = "I hope you will come. Will you? Hope is what I have."
        #expect(LetterMemory.faults(in: ordinary, theirName: "Will Hope").isEmpty)
        #expect(LetterMemory.withoutName(ordinary, theirName: "Will Hope") == ordinary)
        #expect(LetterMemory.faults(in: "We met in May, and I think of it still.", theirName: "May").isEmpty)
        // Used as their name, it is caught and taken out
        #expect(LetterMemory.faults(in: "I thought of you, Will.", theirName: "Will") == ["used their name"])
        #expect(LetterMemory.withoutName("I thought of you, Will.", theirName: "Will") == "I thought of you.")
        #expect(LetterMemory.withoutName("Will, I thought of you.", theirName: "Will") == "I thought of you.")
        #expect(LetterMemory.withoutName("I told Will so.", theirName: "will") == "I told you so.")
    }

    @Test func endearmentsAreCaughtOnlyWhereSaidToThem() {
        for fine in ["My heart aches when you are away.", "My love for you is quiet.", "What I feel is love.", "The light was beautiful.",
                     "You have my heart."] {
            #expect(LetterMemory.faults(in: fine, theirName: nil).isEmpty, "\(fine)")
        }
        for caught in ["Sleep well, my love.", "Goodnight, beautiful.", "Honey, I am home late again.", "I miss you, darling, every day."] {
            #expect(LetterMemory.faults(in: caught, theirName: nil) == ["used a term of endearment"], "\(caught)")
        }
    }

    @Test func curlyApostrophesDoNotLetFlatteryThrough() {
        #expect(LetterMemory.faults(in: "You’re so wonderful.", theirName: nil) == ["flattered them"])
        #expect(LetterMemory.faults(in: "It’ll all work out, and you’ve got this.", theirName: nil) == ["used a platitude"])
    }

    @Test func onlyTheAllergenIsTakenFromAnAllergySentence() {
        let words = LetterMemory.allergenWords(["Has a severe peanut allergy since childhood", "Allergic to tree nuts, especially cashews",
                                                "Loves to cook; allergic to latex"])
        #expect(words.contains("peanut") && words.contains("nut") && words.contains("cashew") && words.contains("latex"))
        for other in ["since", "childhood", "tree", "especially", "cook", "love", "severe"] { #expect(!words.contains(other), "\(other)") }
        #expect(LetterMemory.allergens(in: "As a child I climbed every tree in the park.", words: words).isEmpty)
    }

    @Test func aBannedPhraseTypedWithACurlyApostropheStillMatches() {
        let phraseGuard = PhraseGuard(phrases: ["I’m certain"])
        #expect(phraseGuard.findBanned(in: "Well, I'm certain of it.") == ["i’m certain"])
        #expect(phraseGuard.findBanned(in: "Well, I’m certain of it.") == ["i’m certain"])
    }

    @Test func aLetterOpeningWithTheTwoOfYouIsNotSomeoneElsesStory() {
        for own in ["Yesterday I called your name across the yard.", "What I said last night still stands.", "Nobody said it would be easy to write this."] {
            #expect(!LetterMemory.triviaOpening(in: own), "\(own)")
        }
        #expect(LetterMemory.triviaOpening(in: "The Romans believed the evening star was two stars."))
    }
}

@Suite struct LocalFixTests {
    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var _items: [Reminder] = []
        var items: [Reminder] { lock.withLock { _items } }
        func save(_ reminder: Reminder) { lock.withLock { if let existingIndex = _items.firstIndex(where: { $0.id == reminder.id }) { _items[existingIndex] = reminder } else { _items.append(reminder) } } }
    }

    @Test func aReminderForATimeAlreadyGoneIsNotSet() async throws {
        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 14, minute: 0))!
        let box = Box()
        let tool = RemindersTool(list: { box.items }, save: { box.save($0) }, remove: { _ in }, today: { "2026-11-25" }, now: { now })
        // An explicit moment in the past
        #expect(try await tool.run(["action": "add", "text": "Post the form", "date": "2026-11-25", "time": "09:30", "explicit": true]).hasPrefix("That time has already passed"))
        #expect(try await tool.run(["action": "add", "text": "Post the form", "date": "2026-11-20", "explicit": true]).hasPrefix("That time has already passed"))
        #expect(box.items.isEmpty)
        // A time alone that has gone today means tomorrow, on add and on change alike
        #expect(try await tool.run(["action": "add", "text": "Post the form", "time": "16:00", "explicit": true]) == "Reminder set: Post the form (Wed 25 Nov, 16:00).")
        #expect(try await tool.run(["action": "change", "reminder": "form", "time": "10:00", "explicit": true]) == "Reminder changed: Post the form (Thu 26 Nov, 10:00).")
        #expect(box.items.first?.day == "2026-11-26")
    }

    @Test func aTaskPlannedForTodayPastItsDeadlineIsListedOnce() {
        var snapshot = ChroniclesSnapshot(exportedAt: Date())
        snapshot.tasks = [PlanTask(id: "1", title: "File the return", status: .todo, scheduledDate: "2026-11-25", scheduledTime: nil, scheduledPart: nil,
                            deadline: "2026-11-20", deadlineTime: nil, priority: "none", goalID: nil, milestoneID: nil, openChecklistItems: 0, createdDay: nil)]
        let overview = DayOverview.make(snapshot, today: "2026-11-25")
        #expect(overview.tasksToday.map(\.id) == ["1"])
        #expect(overview.overdue.isEmpty)
    }

    @Test func heavyWeeksAreCountedBackFromThisWeek() {
        func entry(_ day: String, _ tone: JournalTone, topics: [String] = []) -> JournalRecord {
            JournalRecord(id: day + tone.rawValue, day: day, topicIDs: topics, fingerprint: "", tone: tone)
        }
        let heavyThree = [entry("2026-11-24", .heavy), entry("2026-11-17", .heavy), entry("2026-11-10", .heavy), entry("2026-11-01", .light)]
        #expect(JournalDigest.heavyWeeks(heavyThree, today: "2026-11-25", neverMention: []) == 3)
        // A light week in between ends the run; an entry on a never-mention topic doesn't count
        #expect(JournalDigest.heavyWeeks([entry("2026-11-24", .heavy), entry("2026-11-17", .light), entry("2026-11-10", .heavy)],
                                         today: "2026-11-25", neverMention: []) == 1)
        #expect(JournalDigest.heavyWeeks([entry("2026-11-24", .heavy, topics: ["7"])], today: "2026-11-25", neverMention: ["7"]) == 0)
        #expect(JournalDigest.heavyWeeks([], today: "2026-11-25", neverMention: []) == 0)
    }
}
