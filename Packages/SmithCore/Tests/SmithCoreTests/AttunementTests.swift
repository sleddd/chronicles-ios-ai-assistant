import Foundation
import Testing
@testable import SmithCore

@Suite struct AttunementTests {
    @Test func theProductionPromptIsTheOneValidated() {
        #expect(Attunement.prompt == ExperimentalAssessment.classifierV7Observed)
        #expect(Attunement.directions == ExperimentalAssessment.revisedDirections2)
    }

    @Test func policyWithholdsLowEnergyDirectionsWhenProtected() throws {
        func direction(_ category: String, _ explicitDelivery: Bool, _ emotional: Bool) -> String? { Attunement.Decision(category: category, explicitDelivery: explicitDelivery, emotional: emotional).direction }
        #expect(direction("low_energy_engagement", true, false) == nil)
        #expect(direction("low_energy_engagement", false, true) == nil)
        #expect(direction("low_energy_engagement", false, false) == Attunement.directions["low_energy_engagement"])
        #expect(direction("unreciprocated_humor", true, true) == Attunement.directions["unreciprocated_humor"])
        #expect(direction("engaged_listening", false, false) == nil)
        #expect(Attunement.parse(#"{"demonstration_category":"nonsense","explicit_delivery_preference":false,"emotionally_significant_context":false}"#) == nil)
        #expect(Attunement.parse(#"{"type":"object","properties":{}}"#) == nil)
        let protectedDecision = try #require(Attunement.parse(#"{"demonstration_category":"low_energy_engagement","explicit_delivery_preference":true,"emotionally_significant_context":false}"#))
        #expect(protectedDecision.direction == nil && protectedDecision.explicitDelivery)
    }

    @Test func onlyStatedEnergyReachesTheJudgment() {
        let messages: [JSONValue] = [["role": "user", "content": "hi"], ["role": "system", "content": "note"]]
        #expect(Attunement.input(messages: messages, energy: ConversationState.Reading(value: "low", source: .inferred, age: 1)).hasSuffix("already aged): unknown."))
        #expect(Attunement.input(messages: messages, energy: ConversationState.Reading(value: "low", source: .stated, age: 2)).hasSuffix("low (they said so, 2 messages ago)."))
        #expect(!Attunement.input(messages: messages, energy: nil).contains("note"))
        #expect(Attunement.request(messages: messages, energy: nil).effort == "low")
    }
}

/// A speculative reply forced to call a tool: the tool waits at the commit boundary.
@Suite struct SpeculativeToolTests {
    final class Ran: @unchecked Sendable {
        private let lock = NSLock(); private var hitCount = 0
        func hit() { lock.withLock { hitCount += 1 } }
        var count: Int { lock.withLock { hitCount } }
    }

    func speculative(_ gate: CommitGate, _ ran: Ran) -> ChatRunner {
        let transport = RecordingTransport(replies: [SSE.toolCall(id: "t1", name: "react", input: #"{"emoji":"👍"}"#), SSE.textReply("Done.")])
        var runner = ChatRunner(transport: transport, tools: [ReactTool { _ in ran.hit(); return true }])
        runner.beforeTool = { try await gate.pass() }
        return runner
    }

    @Test func aToolWaitsUntilTheReplyIsAcceptedAndThenRuns() async throws {
        let gate = CommitGate(), ran = Ran()
        let runner = speculative(gate, ran)
        let task = Task { try await runner.run(ClaudeRequest(model: .opus, system: [], messages: [["role": "user", "content": "hi"]])) { _ in } }
        try await Task.sleep(for: .milliseconds(200))
        #expect(ran.count == 0)        // generated, not executed
        await gate.accept()
        let result = try await task.value
        #expect(ran.count == 1)
        #expect(result.text == "Done.")
    }

    @Test func aRejectedReplyNeverRunsItsTool() async throws {
        let gate = CommitGate(), ran = Ran()
        let runner = speculative(gate, ran)
        let task = Task { try await runner.run(ClaudeRequest(model: .opus, system: [], messages: [["role": "user", "content": "hi"]])) { _ in } }
        try await Task.sleep(for: .milliseconds(200))
        await gate.reject()
        await #expect(throws: (any Error).self) { try await task.value }
        try await Task.sleep(for: .milliseconds(100))
        #expect(ran.count == 0)
    }

    @Test func aToolCalledAfterAcceptanceRunsAtOnce() async throws {
        let gate = CommitGate(), ran = Ran()
        await gate.accept()
        _ = try await speculative(gate, ran).run(ClaudeRequest(model: .opus, system: [], messages: [["role": "user", "content": "hi"]])) { _ in }
        #expect(ran.count == 1)
    }
}

@Suite struct HeldEventsTests {
    @Test func heldUntilReleasedThenInOrderAndDiscardedMeansNothing() async {
        let (stream, sink) = AsyncStream<ChatEvent>.makeStream()
        let held = HeldEvents(sink)
        held.yield(.sentence("One.")); held.yield(.sentence("Two."))
        held.release()
        held.yield(.sentence("Three."))
        let (stream2, sink2) = AsyncStream<ChatEvent>.makeStream()
        let dropped = HeldEvents(sink2)
        dropped.yield(.sentence("Never."))
        dropped.discard()
        dropped.yield(.sentence("Never either."))
        dropped.release()
        sink.finish(); sink2.finish()
        var got: [String] = [], got2: [String] = []
        for await event in stream { if case .sentence(let sentence) = event { got.append(sentence) } }
        for await event in stream2 { if case .sentence(let sentence) = event { got2.append(sentence) } }
        #expect(got == ["One.", "Two.", "Three."])
        #expect(got2.isEmpty)
    }
}

/// The whole attuned turn, with scripted judgments: direction, none, too late.
@Suite struct AttunedTurnTests {
    final class SlowJudge: ClaudeTransport, @unchecked Sendable {
        let answer: String; let delay: Duration
        init(_ answer: String, after delay: Duration) { self.answer = answer; self.delay = delay }
        func stream(_ request: ClaudeRequest) -> AsyncThrowingStream<SSEEvent, Error> {
            let events = SSE.textReply(answer)
            let delay = delay
            return AsyncThrowingStream { continuation in
                Task { try? await Task.sleep(for: delay); for event in events { continuation.yield(event) }; continuation.finish() }
            }
        }
    }
    static let direct = #"{"demonstration_category":"unreciprocated_humor","explicit_delivery_preference":false,"emotionally_significant_context":false}"#
    static let none = #"{"demonstration_category":"engaged_listening","explicit_delivery_preference":false,"emotionally_significant_context":false}"#
    static let request = ClaudeRequest(model: .opus, system: [], messages: [["role": "user", "content": "right"], ["role": "system", "content": "The time."]])

    func run(judge: ClaudeTransport, replies: [[SSEEvent]], ran: SpeculativeToolTests.Ran) async throws -> (ChatTurnResult, AttunedTurn.Timeline?, [String], RecordingTransport) {
        let transport = RecordingTransport(replies: replies)
        let runner = ChatRunner(transport: transport, tools: [ReactTool { _ in ran.hit(); return true }])
        let (stream, sink) = AsyncStream<ChatEvent>.makeStream()
        let box = AttunementTimeline()
        let result = try await AttunedTurn.run(runner: runner, request: Self.request, judge: judge, energy: nil,
                                               deadline: .milliseconds(300), sink: sink) { box.set($0) }
        sink.finish()
        var said: [String] = []
        for await event in stream { if case .sentence(let sentence) = event { said.append(sentence) } }
        return (result, box.get(), said, transport)
    }

    @Test func aDirectionDiscardsTheSpeculativeReplyAndItsTool() async throws {
        let ran = SpeculativeToolTests.Ran()
        // The speculative reply asks for a tool, then would speak; the directed one just speaks
        let (result, timeline, said, transport) = try await run(judge: SlowJudge(Self.direct, after: .milliseconds(20)),
            replies: [SSE.toolCall(id: "t1", name: "react", input: "{}"), SSE.textReply("Something new.")], ran: ran)
        #expect(timeline?.directed == true)
        #expect(ran.count == 0)
        #expect(said == ["Something new."] && result.text == "Something new.")
        #expect(transport.bodies.last?.contains("Your direction for this reply") == true)
    }

    @Test func noDirectionReleasesTheSpeculativeReply() async throws {
        let ran = SpeculativeToolTests.Ran()
        let (result, timeline, said, transport) = try await run(judge: SlowJudge(Self.none, after: .milliseconds(20)),
            replies: [SSE.textReply("Go on, then.")], ran: ran)
        #expect(timeline?.directed == false && said == ["Go on, then."] && result.text == "Go on, then.")
        #expect(transport.bodies.count == 1)
    }

    @Test func aLateJudgmentIsDiscarded() async throws {
        let ran = SpeculativeToolTests.Ran()
        let (result, timeline, said, _) = try await run(judge: SlowJudge(Self.direct, after: .seconds(2)),
            replies: [SSE.textReply("As it was.")], ran: ran)
        #expect(timeline?.judgment?.hasPrefix("not in time") == true && timeline?.directed == false)
        #expect(said == ["As it was."] && result.text == "As it was.")
    }
}

final class AttunementTimeline: @unchecked Sendable {
    private let lock = NSLock(); private var recorded: AttunedTurn.Timeline?
    func set(_ timeline: AttunedTurn.Timeline) { lock.withLock { recorded = timeline } }
    func get() -> AttunedTurn.Timeline? { lock.withLock { recorded } }
}

@Suite struct HostedSearchTests {
    @Test func aTurnOfferingHostedSearchIsJudgedFirstAndNeverSpeculative() async throws {
        let transport = RecordingTransport(replies: [SSE.textReply("Something new.")])
        let runner = ChatRunner(transport: transport, tools: [])
        var request = AttunedTurnTests.request
        request.tools = [["type": "web_search_20250305", "name": "web_search"]]
        let (stream, sink) = AsyncStream<ChatEvent>.makeStream()
        let box = AttunementTimeline()
        let result = try await AttunedTurn.run(runner: runner, request: request,
                                               judge: AttunedTurnTests.SlowJudge(AttunedTurnTests.direct, after: .milliseconds(50)),
                                               energy: nil, deadline: .milliseconds(500), sink: sink) { box.set($0) }
        sink.finish(); for await _ in stream {}
        // One reply only, written after the judgment and with its direction: no speculative request was sent
        #expect(transport.bodies.count == 1)
        #expect(transport.bodies[0].contains("Your direction for this reply"))
        #expect(box.get()?.sequential == true && result.text == "Something new.")
        #expect(!AttunedTurn.offersHostedSearch(AttunedTurnTests.request))
    }
}
