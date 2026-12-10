import Foundation
import Testing
@testable import SmithCore

@Suite struct ConversationStateTests {
    static let block = #"<conversation_state>{"energy":"low","energy_basis":"stated","receptivity":"open","receptivity_basis":"inferred"}</conversation_state>"#

    @Test func filterTakesTheBlockOutWhateverTheChunks() {
        let whole = Self.block + "\nHello there. How are you?"
        // Every split point, including inside the tags
        for cut in 1..<whole.count {
            var f = StateBlockFilter()
            let i = whole.index(whole.startIndex, offsetBy: cut)
            let out = f.feed(String(whole[..<i])) + f.feed(String(whole[i...])) + f.flush()
            #expect(out == "Hello there. How are you?", "cut at \(cut)")
            #expect(f.captured?.hasPrefix("{\"energy\"") == true)
        }
    }

    @Test func textWithoutABlockPassesUnchanged() {
        var f = StateBlockFilter()
        let out = f.feed("A < b, and <conv") + f.feed("ersation is fine.") + f.flush()
        #expect(out == "A < b, and <conversation is fine.")
        #expect(f.captured == nil)
    }

    @Test func anUnclosedBlockKeepsTheReplyAfterItsJSON() {
        var f = StateBlockFilter()
        let out = f.feed(#"<conversation_state>{"energy":"high","note":"a } in a string"} The reply."#) + f.flush()
        #expect(out == "The reply.")
        #expect(f.captured == #"{"energy":"high","note":"a } in a string"}"#)
    }

    @Test func runnerHidesTheBlockAndReturnsIt() async throws {
        let raw = "<conversation_state>{\"energy\":\"low\",\"energy_basis\":\"stated\"}</conversation_state>\nThat sounds like a long day."
        let transport = RecordingTransport(replies: [SSE.textReply(raw, chunks: 9)])
        let runner = ChatRunner(transport: transport, tools: [])
        let shown = SentenceBox()
        let r = try await runner.run(ClaudeRequest(model: .opus, system: [], messages: [["role": "user", "content": "hi"]])) { e in
            if case .sentence(let s) = e { shown.append(s) }
        }
        #expect(shown.all == ["That sounds like a long day."])
        #expect(r.text == "That sounds like a long day.")
        #expect(r.conversationState == #"{"energy":"low","energy_basis":"stated"}"#)
        // The history keeps the reading, tagged, in front of the reply (never shown)
        let echoed = r.messages.last?["content"]?.array?.compactMap { $0["text"]?.string }
        #expect(echoed == [#"<conversation_state>{"energy":"low","energy_basis":"stated"}</conversation_state>"#, "That sounds like a long day."])
    }

    @Test func anUntaggedReadingGoesBackTaggedAndOnlyOnce() async throws {
        let bare = #"{"energy":"low","energy_basis":"stated","receptivity":"open","receptivity_basis":"inferred"}"#
        let transport = RecordingTransport(replies: [SSE.textReply(bare + "Fair enough.", chunks: 5)])
        let r = try await ChatRunner(transport: transport, tools: []).run(ClaudeRequest(model: .opus, system: [], messages: [["role": "user", "content": "hi"]])) { _ in }
        let echoed = r.messages.last?["content"]?.array?.compactMap { $0["text"]?.string }
        #expect(echoed == ["<conversation_state>" + bare + "</conversation_state>", "Fair enough."])
    }

    @Test func theWrapUpNeverSeesTheReading() {
        let messages: [JSONValue] = [["role": "user", "content": "hi"],
                                     ["role": "assistant", "content": .array([["type": "text", "text": #"<conversation_state>{"energy":"low"}</conversation_state>"#], ["type": "text", "text": "Hello."]])]]
        #expect(WrapUp.transcript(messages, name: "Sam") == "Them: hi\nSam: Hello.")
        #expect(ConversationState.reminder.contains("<conversation_state>"))
    }

    static func reading(_ energy: String, _ eb: String, _ rec: String = "unknown", _ rb: String = "carried") -> String {
        #"{"energy":"\#(energy)","energy_basis":"\#(eb)","receptivity":"\#(rec)","receptivity_basis":"\#(rb)"}"#
    }

    /// One exchange: the reading aged for their message, then what the model wrote taken in.
    static func turn(_ s: ConversationState, _ json: String?) -> ConversationState { s.aged().updated(assessment: json) }

    @Test func readingsStartUnknownAndTakeOnlyKnownValues() {
        #expect(ConversationState().forModel == #"{"energy":"unknown","receptivity":"unknown"}"#)
        var s = Self.turn(ConversationState(), Self.reading("exhausted", "stated", "open", "inferred"))
        #expect(s.energy == nil)
        #expect(s.receptivity == .init(value: "open", source: .inferred))
        s = Self.turn(s, Self.reading("low", "felt like it"))
        #expect(s.energy == nil)
        s = Self.turn(s, "not json")
        #expect(s.receptivity?.age == 2)
        #expect(s.aged().receptivity == nil, "an inference from more than two messages back is not sent")
    }

    @Test func whatTheySaidOutweighsAnInferenceForAWhile() {
        var s = Self.turn(ConversationState(), Self.reading("low", "stated"))
        // The next message reads livelier, but they said they were tired just before
        s = Self.turn(s, Self.reading("high", "inferred"))
        #expect(s.energy?.value == "low" && s.energy?.source == .stated)
        // Two messages on, the inference may take over
        s = Self.turn(s, Self.reading("high", "inferred"))
        #expect(s.energy == .init(value: "high", source: .inferred))
        // And something they say replaces it at once
        s = Self.turn(s, Self.reading("moderate", "stated"))
        #expect(s.energy == .init(value: "moderate", source: .stated))
    }

    @Test func readingsFadeBeforeTheMessageTheyWouldBeStaleFor() {
        var s = Self.turn(ConversationState(), Self.reading("low", "stated", "open", "inferred"))
        for _ in 0..<2 { s = Self.turn(s, Self.reading("low", "carried", "open", "carried")) }
        // The inference is now from two messages back; with the next message it is too old to send
        #expect(s.receptivity != nil)
        #expect(s.aged().receptivity == nil)
        #expect(s.aged().energy?.age == 3)
        for _ in 0..<3 { s = Self.turn(s, Self.reading("low", "carried")) }
        #expect(s.energy?.age == 5)
        #expect(s.aged().aged().energy == nil)
        #expect(s.aged().forModel.contains(#""energy_basis":"stated""#))
        #expect(s.aged().forModel.contains(#""energy_messages_ago":6"#))
    }

    @Test func aBlockNeverLeaksWhateverGoesWrong() {
        // No end tag: the JSON ends it, and the reply follows
        var f = StateBlockFilter()
        var out = f.feed(#"<conversation_state>{"energy":"low"} Hello there."#) + f.flush()
        #expect(out == "Hello there.")
        #expect(f.captured == #"{"energy":"low"}"#)
        // Cut off in the middle of the JSON: nothing of it is shown
        f = StateBlockFilter()
        out = f.feed(#"<conversation_state>{"energy":"lo"#) + f.flush()
        #expect(out == "")
        // Far too long, never closed: dropped
        f = StateBlockFilter()
        out = f.feed("<conversation_state>{" + String(repeating: "x", count: 2000)) + f.feed(" more") + f.flush()
        #expect(!out.contains("x") && !out.contains("{"))
        // A stray end tag is never shown, even split across chunks
        f = StateBlockFilter()
        out = f.feed("Hi there.</conversation") + f.feed("_state> And more.") + f.flush()
        #expect(out == "Hi there. And more.")
    }

    @Test func promptCarriesThePrinciplesAndTheAssessmentLast() {
        let ctx = SmithContext(snapshot: nil, journalDigest: nil, aboutYou: nil, recentConversations: [], concerns: [],
                               freshnessNote: nil, privateBillIDs: [])
        let sent = ctx.stableBlocks(spoken: false).map(\.text).joined()
        #expect(sent.contains(SmithContext.participation) == SmithContext.participationOn)
        #expect(sent.hasSuffix(ConversationState.instructions) == SmithContext.assessmentOn)
    }
}

final class SentenceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func append(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
}

@Suite struct ReplyTimingTests {
    @Test func theRunnerTimesTheAssessmentAndTheFirstSentence() async throws {
        let raw = "<conversation_state>{\"energy\":\"low\"}</conversation_state>\nHello there. More."
        let runner = ChatRunner(transport: RecordingTransport(replies: [SSE.textReply(raw, chunks: 6)]), tools: [])
        let r = try await runner.run(ClaudeRequest(model: .opus, system: [], messages: [["role": "user", "content": "hi"]])) { _ in }
        let t = r.timing
        #expect(t.firstText != nil && t.assessmentDone != nil && t.firstSentence != nil && t.total != nil)
        #expect(t.firstText! <= t.assessmentDone! && t.assessmentDone! <= t.firstSentence! && t.firstSentence! <= t.total!)
        #expect(t.assessmentCharacters == #"{"energy":"low"}"#.count)
        #expect(t.summary.contains("Time spent on the assessment"))
    }
}

@Suite struct AssessmentEvidenceTests {
    @Test func theSameInferenceAgainDoesNotRenewIt() {
        let low = #"{"energy":"low","energy_basis":"inferred","receptivity":"unknown","receptivity_basis":"carried"}"#
        var s = ConversationState().aged().updated(assessment: low)
        s = s.aged().updated(assessment: low)
        s = s.aged().updated(assessment: low)
        #expect(s.energy?.age == 2)
        #expect(s.aged().energy == nil)
    }

    @Test func theRawStartShowsWhatTheModelWrote() async throws {
        let runner = ChatRunner(transport: RecordingTransport(replies: [SSE.textReply("No block here. Just words.")]), tools: [])
        let r = try await runner.run(ClaudeRequest(model: .opus, system: [], messages: [["role": "user", "content": "hi"]])) { _ in }
        #expect(r.conversationState == nil)
        #expect(r.timing.rawStart == "No block here. Just words.")
        #expect(r.timing.toolStepsBeforeText == 0)
    }
}

@Suite struct FilterRepairTests {
    static let bare = #"{"energy":"moderate","energy_basis":"inferred","receptivity":"open","receptivity_basis":"inferred"}"#

    @Test func aBareReadingAtTheStartIsTakenWhateverTheChunks() {
        // What Luna wrote: the reading with no tags, the reply straight after it
        let whole = Self.bare + "Fair—I still choose the printing press."
        for cut in 1..<whole.count {
            var f = StateBlockFilter()
            let i = whole.index(whole.startIndex, offsetBy: cut)
            let out = f.feed(String(whole[..<i])) + f.feed(String(whole[i...])) + f.flush()
            #expect(out == "Fair—I still choose the printing press.", "cut at \(cut)")
            #expect(f.captured == Self.bare)
        }
        var f = StateBlockFilter()
        #expect(f.feed("  \n" + Self.bare + "\n\nHello.") + f.flush() == "Hello.")
    }

    @Test func taggedReadingsStillWork() {
        var f = StateBlockFilter()
        #expect(f.feed("<conversation_state>" + Self.bare + "</conversation_state> Hi.") + f.flush() == "Hi.")
        #expect(f.captured == Self.bare)
    }

    @Test func jsonTheyAskedForIsTheReply() {
        // Other keys, other values, or not at the start: the reply, untouched
        let asked = [
            #"{"energy":"moderate","receptivity":"open","date":"today"}"#,
            #"{"energy":7,"receptivity":"open"}"#,
            #"{"energy":"tired","receptivity":"open"}"#,
            #"{"energy":"low"}"#,
            #"{"mood":"fine"} and that's the file."#,
        ]
        for text in asked {
            var f = StateBlockFilter()
            #expect(f.feed(text) + f.flush() == text)
            #expect(f.captured == nil)
        }
        var f = StateBlockFilter()
        let later = "Here it is: " + Self.bare
        #expect(f.feed(later) + f.flush() == later)
        #expect(f.captured == nil)
    }

    @Test func aMalformedOrCutOffBareReadingIsNeverShown() {
        var f = StateBlockFilter()
        #expect(f.feed(#"{"energy":"low","energy_basis":"sta"#) + f.flush() == "")
        // Cut off JSON that isn't the reading is still shown
        var g = StateBlockFilter()
        #expect(g.feed(#"{"name":"Atlas","#) + g.flush() == #"{"name":"Atlas","#)
    }

    @Test func theHistoryLosesABareReadingToo() {
        let content: [JSONValue] = [["type": "text", "text": .string(Self.bare + "Fair enough.")]]
        #expect(ChatRunner.withoutStateBlock(content).first?["text"]?.string == "Fair enough.")
        let asked: [JSONValue] = [["type": "text", "text": #"{"energy":7,"receptivity":"open"}"#]]
        #expect(ChatRunner.withoutStateBlock(asked) == asked)
    }

    @Test func aMisspeltEndTagIsNeverShown() {
        for cut in [5, 30, 52, 60] {
            let whole = #"<conversation_state>{"energy":"low","energy_basis":"stated"}</conversation_t> Sounds like it."#
            var f = StateBlockFilter()
            let i = whole.index(whole.startIndex, offsetBy: cut)
            let out = f.feed(String(whole[..<i])) + f.feed(String(whole[i...])) + f.flush()
            #expect(out == "Sounds like it.", "cut at \(cut)")
            #expect(f.captured == #"{"energy":"low","energy_basis":"stated"}"#)
        }
        var f = StateBlockFilter()
        #expect(f.feed("Fine.</conversation> Really.") + f.flush() == "Fine. Really.")
    }

    @Test func aClauseTakenOutLeavesNoDoublePunctuation() {
        let g = PhraseGuard(phrases: ["no more questions"])
        #expect(g.scrub("Simpler: no more questions, and we can just talk.") == "Simpler, and we can just talk.")
        #expect(PhraseGuard(phrases: ["I'm here"]).scrub("Hi — I’m here. Quiet hello?") == "Hi. Quiet hello?")
    }
}

@Suite struct ExperimentalAssessmentTests {
    @Test func eachVariantChangesEveryPartItMeansTo() {
        let plain = ConversationState.instructions
        #expect(ExperimentalAssessment.instructions(uncertainty: true, dimensions: []).contains("Ambiguous conversational signals may remain ambiguous."))
        let x = ExperimentalAssessment.instructions(uncertainty: true, dimensions: ["leadership", "uptake"])
        #expect(x.contains("and who is leading the conversation, how their latest message takes up the conversation, in the context"))
        #expect(x.contains("containing only energy, receptivity, leadership, uptake, each with its basis."))
        #expect(x.contains(#""uptake": "acknowledgment" | "appreciation""#))
        #expect(ExperimentalAssessment.instructions(uncertainty: false, dimensions: []) == plain)
    }

    @Test func extraReadingsAreReadAgedAndSent() {
        let json = #"{"energy":"unknown","energy_basis":"carried","receptivity":"open","receptivity_basis":"inferred","leadership":"companion_led","leadership_basis":"inferred","uptake":"acknowledgment","uptake_basis":"inferred"}"#
        let e = ExperimentalAssessment.Extra(dimensions: ["leadership", "uptake"]).updated(assessment: json)
        #expect(e.readings["uptake"]?.value == "acknowledgment")
        #expect(e.aged().note(with: ConversationState()).contains(#""leadership":"companion_led""#))
        #expect(e.aged().aged().aged().readings.isEmpty)
    }
}

@Suite struct JudgmentStageTests {
    @Test func judgmentIsAddedToTheAssessmentAndItsFormat() {
        let j = ExperimentalAssessment.withJudgment(ConversationState.instructions)
        #expect(j.contains("containing energy, energy_basis, receptivity and receptivity_basis, then approach."))
        #expect(j.contains(#""approach": "<a few words>"}."#))
        #expect(j.contains("The assessment describes what is happening; the approach is your judgment"))
        #expect(Set(ExperimentalAssessment.demonstrations.keys) == Set(ExperimentalAssessment.categories.filter { $0 != "none" }))
        #expect(ExperimentalAssessment.demonstrationNote("none") == nil)
        #expect(ExperimentalAssessment.classifierV4.contains("take precedence over inferred conversational needs") && ExperimentalAssessment.classifierV4.contains("Requests for quiet, space or cessation of conversation belong in this category.") && ExperimentalAssessment.classifierV4.contains("Distinguish declining a subject from requesting quiet"))
        #expect(ExperimentalAssessment.revisedDirections["ambiguous_acknowledgment"]?.contains("evening") == false && ExperimentalAssessment.revisedDirections["low_energy_engagement"] == ExperimentalAssessment.selectiveOracleDirections["low_energy_engagement"])
        #expect(ExperimentalAssessment.classifierV5.contains("Asking a question establishes a desired subject") && ExperimentalAssessment.classifierV5.contains("does not exclude this classification") && !ExperimentalAssessment.classifierV5.contains("take precedence over inferred conversational needs"))
        // The prompts as the harness sends them, for classifier replays (SMITH_DUMP_CLASSIFIERS=<dir>)
        if let dir = ProcessInfo.processInfo.environment["SMITH_DUMP_CLASSIFIERS"] {
            for (n, t) in [("v3", ExperimentalAssessment.classifierV3), ("v4", ExperimentalAssessment.classifierV4), ("v5", ExperimentalAssessment.classifierV5), ("v6", ExperimentalAssessment.classifierV6), ("v7", ExperimentalAssessment.classifierV7), ("v7-observed", ExperimentalAssessment.classifierV7Observed), ("v7-continuity", ExperimentalAssessment.classifierV7Continuity)] {
                try? t.write(toFile: dir + "/classifier-\(n).txt", atomically: true, encoding: .utf8)
            }
        }
        #expect(ExperimentalAssessment.classifierV6.contains("Reduced energy alone does not warrant intervention.") && !ExperimentalAssessment.classifierV6.contains("does not exclude this classification") && ExperimentalAssessment.classifierV6.contains("Asking a question establishes a desired subject"))
        #expect(ExperimentalAssessment.classifierV7.contains("rather than whether reduced energy is present") && !ExperimentalAssessment.classifierV7.contains("Reduced energy may persist"))
        // The frozen policy: the classifier observes, code decides
        #expect(ExperimentalAssessment.eligible(category: "low_energy_engagement", explicitDelivery: true, emotional: false) == nil)
        #expect(ExperimentalAssessment.eligible(category: "low_energy_engagement", explicitDelivery: false, emotional: true) == nil)
        #expect(ExperimentalAssessment.eligible(category: "low_energy_engagement", explicitDelivery: false, emotional: false) == "low_energy_engagement")
        #expect(ExperimentalAssessment.eligible(category: "unreciprocated_humor", explicitDelivery: true, emotional: true) == "unreciprocated_humor")
        #expect(ExperimentalAssessment.eligible(category: "ambiguous_acknowledgment", explicitDelivery: false, emotional: false, continuing: true) == nil)
        #expect(ExperimentalAssessment.eligible(category: "explicit_disinterest", explicitDelivery: false, emotional: false, continuing: true) == "explicit_disinterest")
        #expect(ExperimentalAssessment.eligible(category: "unreciprocated_humor", explicitDelivery: false, emotional: false, continuing: true) == "unreciprocated_humor")
        #expect(ExperimentalAssessment.eligible(category: "low_energy_engagement", explicitDelivery: false, emotional: false, continuing: true) == "low_energy_engagement")
        #expect(ExperimentalAssessment.statedOnly(ConversationState.Reading(value: "low", source: .inferred)) == nil)
        #expect(ExperimentalAssessment.statedOnly(ConversationState.Reading(value: "low", source: .stated))?.value == "low")
        #expect(ExperimentalAssessment.classifierV7Observed.hasPrefix(ExperimentalAssessment.classifierV7))
        #expect(ExperimentalAssessment.energyLine(ConversationState.Reading(value: "low", source: .stated, age: 2)).hasSuffix("low (they said so, 2 messages ago)."))
        #expect(ExperimentalAssessment.simple.contains("containing only energy and receptivity.") && !ExperimentalAssessment.simple.contains("_basis"))
    }
}

@Suite struct EffortTransportTests {
    @Test func openAIChatCompletionsCarriesTheEffort() {
        let low = ClaudeRequest(model: .sonnet, effort: "low", system: [], messages: [["role": "user", "content": "hi"]])
        #expect(OpenAIFormat.body(low, model: "gpt-5.5", provider: .openai)["reasoning_effort"]?.string == "low")
        // Asked for none when a model needs reasoning off: still none
        #expect(OpenAIFormat.body(low, model: "gpt-5.5", provider: .openai, noReasoning: true)["reasoning_effort"]?.string == "none")
        // Other providers: unchanged
        #expect(OpenAIFormat.body(low, model: "gemini-x", provider: .gemini)["reasoning_effort"] == nil)
        // The Responses API already carried it
        #expect(OpenAIResponsesFormat.body(low, model: "gpt-5.5")["reasoning"]?["effort"]?.string == "low")
    }
}
