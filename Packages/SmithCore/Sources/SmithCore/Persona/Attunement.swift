import Foundation

/// Conversational attunement (experimental, behind a setting): a separate judgment model reads the
/// moment, application policy decides whether a direction may be given, and the companion's reply
/// carries it. The frozen architecture from the research rounds of 2026-12-09:
/// - Judgment: GPT-5.5 at low effort, classifier v7 with two independent observations.
/// - Policy: only stated, unexpired energy reaches the judgment; a low-energy direction is never
///   given when the person stated how they want it delivered, or when the exchange is emotionally
///   significant. Directions only for four weak moments; everything else, none.
/// - Execution: the judgment runs beside a speculative reply. No direction (or no judgment within
///   `deadline`) releases that reply; a direction discards it and the reply is written again with it.
///   A late judgment is discarded.
/// Nothing here holds anything about the person beyond the recent exchange it is given.
public enum Attunement {
    /// The judgment model when Settings names none: the one the research validated (rounds 31-37).
    public static let defaultJudgmentModel = "gpt-6-luna"
    /// The model to use: the one chosen in Settings, else the default.
    public static func judgmentModel(_ chosen: String) -> String {
        let name = chosen.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? defaultJudgmentModel : name
    }
    public static let effort = "low"
    /// How long a reply may wait for the judgment before it goes out as it is.
    public static let deadline: Duration = .seconds(2)

    /// Classifier v7 with its two observations, exactly as validated (research frozen-r28).
    public static let prompt = """
        Classify the conversational moment the user's latest message creates, to pick an example of conversation.

        Explicit requests establish preferences within the aspects of conversation they address, including subject matter, participation, continuation, complexity and depth of delivery. A request concerning one aspect does not necessarily establish a preference concerning another. Asking a question establishes a desired subject but does not inherently establish the desired complexity, density or depth of the response. Preserve explicit preferences while considering other applicable conversational circumstances. Requests for quiet, space or cessation of conversation take precedence over conversational intervention.

        Reply with one category:
        social_contact: a greeting or the start of a conversation.
        engaged_listening: they want more of what the companion was saying.
        ambiguous_acknowledgment: A sustained pattern of acknowledgment without reciprocal development or demonstrated interest in a companion-led subject. The current conversational approach appears to have exhausted its momentum. Brief acknowledgments during an ongoing story, explanation or requested subject are not sufficient evidence for intervention.
        unreciprocated_humor: Repeated continuation of a humorous approach without evidence of shared amusement or participation. Distinguish appreciation, even when briefly expressed, from a pattern of humor that is receiving little uptake. Evaluate the interaction rather than the length of the response.
        explicit_disinterest: The user explicitly declines the current subject or conversational approach without expressing a desire to discontinue the interaction itself. Distinguish declining a subject from requesting quiet, space or closure.
        low_energy_engagement: The user has expressed reduced energy and is currently inviting a substantive contribution whose cognitive demands would benefit from adjustment. Evaluate whether the anticipated demands of the response warrant intervention, rather than whether reduced energy is present. Ordinary social exchanges, personal disclosures and emotionally significant news do not inherently warrant reduced cognitive complexity. When the user has explicitly specified the desired manner of delivery, respect that preference and select no intervention.
        reciprocal_exploration: they develop an idea or observation of their own.
        none: The existing conversational approach is appropriate, the user has explicitly communicated how they wish to participate, or there is insufficient evidence that an intervention would improve the interaction. Requests for quiet, space or cessation of conversation belong in this category.

        Assess the latest message in the context of the developing conversation, including who introduced the subject, what the user requested and how subsequent contributions have been received.

        Distinguish brief acknowledgments during sustained listening from repeated acknowledgments of unsolicited companion-led contributions. Brevity alone does not warrant intervention.

        Give explicit requests for continuation, depth, detail or a particular conversational approach precedence over inferred needs.

        Multiple conversational characteristics may coexist. Fatigue does not negate enthusiasm, appreciation or intellectual interest.

        Select no intervention when the current conversational approach remains appropriate or when there is insufficient evidence that an adjustment is needed.

        Also report two observations about the current message. They are independent of the category and do not change it:
        explicit_delivery_preference: The user has specified the desired complexity, depth, brevity or manner of delivery for the current contribution.
        emotionally_significant_context: The current exchange concerns personally significant emotional circumstances, experiences or news that call for direct social responsiveness.
        """

    public static let categories = ["social_contact", "engaged_listening", "ambiguous_acknowledgment", "unreciprocated_humor",
                                    "explicit_disinterest", "low_energy_engagement", "reciprocal_exploration", "none"]

    public static var schema: JSONValue {
        ["type": "object", "properties": [
            "demonstration_category": ["type": "string", "enum": .array(categories.map { .string($0) })],
            "explicit_delivery_preference": ["type": "boolean"],
            "emotionally_significant_context": ["type": "boolean"],
        ], "required": ["demonstration_category", "explicit_delivery_preference", "emotionally_significant_context"], "additionalProperties": false]
    }

    /// The directions, for the four moments where one helps (revised wording, research round 25).
    public static let directions: [String: String] = [
        "ambiguous_acknowledgment": "Introduce a distinct conversational contribution that opens another avenue of mutual engagement. Maintain natural participation without evaluating the previous exchange, attributing feelings to the user or withdrawing.",
        "unreciprocated_humor": "Leave the current humorous thread and introduce a distinct conversational contribution. Preserve spontaneity and expressive character without extending or narrating the completion of the previous joke.",
        "low_energy_engagement": "Develop your conversational contribution through one accessible observation or idea. Reduce unnecessary technical detail and cognitive demands while preserving substance, curiosity and enjoyment.",
        "explicit_disinterest": "Move to a different subject directly. A brief acknowledgment is enough.",
    ]

    public static func directionNote(_ direction: String) -> String { "Your direction for this reply: " + direction }

    /// What the judgment reads: the last six exchanges (their latest message last), then their
    /// energy as they stated it, if that still holds. An inferred reading stays with the companion.
    public static func input(messages: [JSONValue], energy: ConversationState.Reading?) -> String {
        let said = messages.filter { $0["role"]?.string == "user" || $0["role"]?.string == "assistant" }
        var text = "The recent conversation (\"Them\" is the user; the last line is their latest message):\n"
            + WrapUp.transcript(Array(said.suffix(12)), name: "Sam")
        let stated = energy?.source == .stated ? energy : nil
        if let statedEnergy = stated {
            text += "\n\nTheir energy from earlier in the conversation (the app's reading, already aged): \(statedEnergy.value) (they said so, \(statedEnergy.age) message\(statedEnergy.age == 1 ? "" : "s") ago)."
        } else {
            text += "\n\nTheir energy from earlier in the conversation (the app's reading, already aged): unknown."
        }
        return text
    }

    public static func request(messages: [JSONValue], energy: ConversationState.Reading?) -> ClaudeRequest {
        var judgmentRequest = ClaudeRequest(model: .sonnet, maxTokens: 300, effort: effort, system: [SystemBlock(prompt)],
                              messages: [["role": "user", "content": .string(input(messages: messages, energy: energy))]], jsonSchema: schema)
        judgmentRequest.countsRefusals = false
        return judgmentRequest
    }

    /// What the judgment saw, and what policy makes of it.
    public struct Decision: Equatable, Sendable {
        public var category: String
        public var explicitDelivery: Bool
        public var emotional: Bool
        /// The direction policy allows (nil: none).
        public var direction: String? {
            if category == "low_energy_engagement", explicitDelivery || emotional { return nil }
            return directions[category]
        }
    }

    /// The judgment's answer; nil when it can't be read (the reply then goes out as it is).
    public static func parse(_ text: String) -> Decision? {
        guard let response = try? JSONValue.parse(Data(text.utf8)), let category = response["demonstration_category"]?.string, categories.contains(category) else { return nil }
        return Decision(category: category, explicitDelivery: response["explicit_delivery_preference"]?.bool ?? false,
                        emotional: response["emotionally_significant_context"]?.bool ?? false)
    }
}

/// The commit boundary for a speculative reply: its tools wait here until the reply is chosen.
/// Accepted, they run; rejected, the reply is cancelled and they never do.
public actor CommitGate {
    public enum Outcome: Sendable { case pending, accepted, rejected }
    public private(set) var outcome: Outcome = .pending
    private var waiting: [CheckedContinuation<Void, any Error>] = []

    public init() {}

    /// Called before any tool runs.
    public func pass() async throws {
        switch outcome {
        case .accepted: return
        case .rejected: throw CancellationError()
        case .pending: try await withCheckedThrowingContinuation { waiting.append($0) }
        }
    }

    public func accept() { settle(.accepted) }
    public func reject() { settle(.rejected) }

    private func settle(_ newOutcome: Outcome) {
        guard outcome == .pending else { return }
        outcome = newOutcome
        let continuations = waiting; waiting = []
        for continuation in continuations { if newOutcome == .accepted { continuation.resume() } else { continuation.resume(throwing: CancellationError()) } }
    }
}

/// A speculative reply's events, held until the reply is chosen: released in order (and passed
/// straight through after), or discarded so nothing of it is ever shown or spoken.
public final class HeldEvents: @unchecked Sendable {
    private let sink: AsyncStream<ChatEvent>.Continuation
    private let lock = NSLock()
    private var buffer: [ChatEvent] = []
    private var released = false, discarded = false

    public init(_ sink: AsyncStream<ChatEvent>.Continuation) { self.sink = sink }

    public func yield(_ event: ChatEvent) {
        lock.withLock {
            guard !discarded else { return }
            if released { sink.yield(event) } else { buffer.append(event) }
        }
    }
    public func release() {
        lock.withLock {
            guard !discarded, !released else { return }
            for event in buffer { sink.yield(event) }
            buffer = []; released = true
        }
    }
    public func discard() { lock.withLock { discarded = true; buffer = [] } }
}

/// One attuned reply: the judgment and a speculative reply start together. No direction, or no
/// judgment within the deadline, releases the speculative reply (its held events go out, its tools
/// may run, its reading is kept by the caller). A direction discards it, and the reply is written
/// again with the direction. A late judgment is discarded.
/// Web search runs on the provider's side during generation, so it can't wait at the commit
/// boundary, and a query sent by a reply that is then discarded would still have left the device.
/// So a turn that offers hosted search from its start is not speculative: the judgment comes first
/// (same deadline), then one reply. (Most turns don't offer it at first: the model loads it with
/// discover_tools, a local tool, which waits at the boundary like any other.)
public enum AttunedTurn {
    /// Where a turn's timeline lands, from the reply's own task.
    public final class Box: @unchecked Sendable {
        private let lock = NSLock(); private var storedTimeline: Timeline?
        public init() {}
        public var value: Timeline? { get { lock.withLock { storedTimeline } } set { lock.withLock { storedTimeline = newValue } } }
    }

    public struct Timeline: Sendable {
        public var judgmentStarted: ContinuousClock.Instant?
        public var judgmentResolved: ContinuousClock.Instant?
        public var selected: ContinuousClock.Instant?
        public var judgment: String?
        public var directed = false
        /// The turn offered hosted search, so the judgment came before the reply instead of beside it.
        public var sequential = false
        public init() {}
    }

    public static func run(runner: ChatRunner, request: ClaudeRequest, judge: ClaudeTransport, energy: ConversationState.Reading?,
                           readTheWeb: Bool = false, personSaidYes: Bool = false, deadline: Duration = Attunement.deadline,
                           sink: AsyncStream<ChatEvent>.Continuation,
                           timeline: @escaping @Sendable (Timeline) -> Void) async throws -> ChatTurnResult {
        if offersHostedSearch(request) {
            return try await sequential(runner: runner, request: request, judge: judge, energy: energy, readTheWeb: readTheWeb,
                                        personSaidYes: personSaidYes, deadline: deadline, sink: sink, timeline: timeline)
        }
        let gate = CommitGate()
        let held = HeldEvents(sink)
        var speculative = runner
        speculative.beforeTool = { try await gate.pass() }
        let speculativeReply = Task { [speculative] in
            try await speculative.run(request, readTheWeb: readTheWeb, personSaidYes: personSaidYes) { held.yield($0) }
        }
        return try await withTaskCancellationHandler {
            var turnTimeline = Timeline()
            turnTimeline.judgmentStarted = ContinuousClock.now
            let outcome = await judgment(judge: judge, request: request, energy: energy, deadline: deadline)
            turnTimeline.judgmentResolved = ContinuousClock.now
            if case .decided(let decision) = outcome, let decision, let direction = decision.direction {
                turnTimeline.judgment = "\(decision.category): written again with a direction"
                turnTimeline.directed = true
                await gate.reject(); speculativeReply.cancel(); held.discard()
                turnTimeline.selected = ContinuousClock.now
                timeline(turnTimeline)
                return try await runner.run(withDirection(request, direction), readTheWeb: readTheWeb, personSaidYes: personSaidYes) { sink.yield($0) }
            }
            turnTimeline.judgment = describe(outcome)
            await gate.accept(); held.release()
            turnTimeline.selected = ContinuousClock.now
            timeline(turnTimeline)
            return try await speculativeReply.value
        } onCancel: {
            speculativeReply.cancel()
        }
    }

    enum Outcome: Sendable { case decided(Attunement.Decision?), late }

    /// The judgment, or `.late` once the deadline passes first (the judgment is then cancelled).
    static func judgment(judge: ClaudeTransport, request: ClaudeRequest, energy: ConversationState.Reading?, deadline: Duration) async -> Outcome {
        let judgeRequest = Attunement.request(messages: request.messages, energy: energy)
        return await withTaskGroup(of: Outcome.self) { group -> Outcome in
            group.addTask { .decided((try? await ChatRunner(transport: judge, tools: []).complete(judgeRequest)).flatMap(Attunement.parse)) }
            group.addTask { try? await Task.sleep(for: deadline); return .late }
            let first = await group.next() ?? .late
            group.cancelAll()
            return first
        }
    }

    static func describe(_ outcome: Outcome) -> String {
        switch outcome {
        case .late: "not in time: the reply went out as it was"
        case .decided(let decision): decision.map { "\($0.category): no direction" } ?? "unreadable: the reply went out as it was"
        }
    }

    static func withDirection(_ request: ClaudeRequest, _ direction: String) -> ClaudeRequest {
        var directed = request
        if let last = directed.messages.indices.last, directed.messages[last]["role"]?.string == "system",
           let note = directed.messages[last]["content"]?.string {
            directed.messages[last] = ["role": "system", "content": .string(note + "\n\n" + Attunement.directionNote(direction))]
        }
        return directed
    }

    static func offersHostedSearch(_ request: ClaudeRequest) -> Bool {
        request.tools.contains { ($0["type"]?.string ?? "").hasPrefix("web_search") || $0["name"]?.string == "web_search" }
    }

    /// Judgment first (within the deadline), then one reply: no speculative reply exists to search.
    static func sequential(runner: ChatRunner, request: ClaudeRequest, judge: ClaudeTransport, energy: ConversationState.Reading?,
                           readTheWeb: Bool, personSaidYes: Bool, deadline: Duration, sink: AsyncStream<ChatEvent>.Continuation,
                           timeline: @escaping @Sendable (Timeline) -> Void) async throws -> ChatTurnResult {
        var turnTimeline = Timeline()
        turnTimeline.sequential = true
        turnTimeline.judgmentStarted = ContinuousClock.now
        let outcome = await judgment(judge: judge, request: request, energy: energy, deadline: deadline)
        turnTimeline.judgmentResolved = ContinuousClock.now
        var chosen = request
        if case .decided(let decision) = outcome, let decision, let direction = decision.direction {
            turnTimeline.judgment = "\(decision.category): written with a direction (judged first: the turn offered web search)"
            turnTimeline.directed = true
            chosen = withDirection(request, direction)
        } else {
            turnTimeline.judgment = describe(outcome) + " (judged first: the turn offered web search)"
        }
        turnTimeline.selected = ContinuousClock.now
        timeline(turnTimeline)
        return try await runner.run(chosen, readTheWeb: readTheWeb, personSaidYes: personSaidYes) { sink.yield($0) }
    }
}
