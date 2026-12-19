import Foundation
import Testing
@testable import SmithCore

/// What actually leaves for the model, checked on the serialized request (and on each
/// provider's own body), not on the tool registry or the discovery tool.
@Suite struct OutgoingContextTests {
    /// Records each request as it is handed to the provider.
    final class Capture: ClaudeTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var _requests: [ClaudeRequest] = []
        private var replies: [[SSEEvent]]
        init(replies: [[SSEEvent]]) { self.replies = replies }
        var requests: [ClaudeRequest] { lock.withLock { _requests } }
        func stream(_ request: ClaudeRequest) -> AsyncThrowingStream<SSEEvent, Error> {
            let events: [SSEEvent] = lock.withLock {
                _requests.append(request)
                return replies.isEmpty ? SSE.textReply("Okay.") : replies.removeFirst()
            }
            return AsyncThrowingStream { continuation in events.forEach { continuation.yield($0) }; continuation.finish() }
        }
    }

    /// The chat's tools as the app registers them (SmithBrain.tools): every one of them.
    static func registry() -> [LocalTool] {
        let actionContext = ChroniclesActionContext(writer: { nil }, snapshot: { nil }, topicID: { _ in nil }, hiddenTopicIDs: { [] },
                                          estimateNutrients: { _, _, _ in nil }, didWrite: { _ in })
        let smith: @Sendable () -> SmithContext = {
            SmithContext(snapshot: nil, journalDigest: nil, aboutYou: nil, recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        }
        let reads: [LocalTool] = [
            TodayOverviewTool(context: smith), FindTasksTool(snapshot: { nil }), PlanReviewTool(snapshot: { nil }, today: { "2026-12-08" }),
            GoalsProgressTool(snapshot: { nil }), BillsDueTool(context: smith), MedicationsTool(snapshot: { nil }, today: { "2026-12-08" }),
            FindMediaTool(snapshot: { nil }), PrioritiesTool(snapshot: { nil }), CurrentTimeTool(), WeatherTool { "Sunny" }, NewsTool(),
            MemoryTool { _ in "Saved." }, SearchJournalTool { _ in nil }, FindTagsTool { [] }, ReactTool { _ in true }, ExpressTool { _ in },
            JournalSummaryTool { nil }, MorningBriefingTool { "" }, ShowDayListTool { [] },
            RemindersTool(list: { [] }, save: { _ in }, remove: { _ in }, today: { "2026-12-08" }),
            SaveConversationTool(actionContext) { [] }, SaveMessageTool(actionContext) { [] },
        ]
        var seen = Set<String>()
        return (reads + ChroniclesActionTools.all(actionContext, userMessage: "")).filter { seen.insert($0.name).inserted }
    }

    static func runner(_ transport: ClaudeTransport, history: [JSONValue], all: [LocalTool]) -> ChatRunner {
        let exposure = ToolExposure.forTurn(history: history, webSearchPossible: true)
        let catalog = Dictionary(all.map { ($0.name, $0.description) }, uniquingKeysWith: { firstDescription, _ in firstDescription })
        var chatRunner = ChatRunner(transport: transport, tools: all + [DiscoverToolsTool(exposure: exposure, catalog: catalog)])
        chatRunner.exposure = exposure
        return chatRunner
    }

    /// The system prompt as a typed reply sends it, memory off.
    static let instructions = SmithContext(snapshot: nil, journalDigest: nil, aboutYou: nil, recentConversations: [], concerns: [],
                                           freshnessNote: nil, privateBillIDs: []).stableBlocks(spoken: false)

    static func request(_ runner: ChatRunner, _ messages: [JSONValue]) -> ClaudeRequest {
        ClaudeRequest(model: .opus, maxTokens: 16000, effort: "low",
                      system: Self.instructions, messages: messages, tools: runner.toolDefinitions(webSearch: true))
    }

    static func names(_ request: ClaudeRequest) -> Set<String> { Set(request.tools.compactMap { $0["name"]?.string }) }
    /// Rough input tokens: the serialized body's characters / 4.
    static func tokens(_ request: ClaudeRequest) -> Int { request.body.jsonText.count / 4 }
    /// How many tools' own descriptions appear anywhere in the serialized body.
    static func describedTools(_ request: ClaudeRequest, _ all: [LocalTool]) -> Int {
        let text = request.body.jsonText
        return all.filter { text.contains(JSONValue.string($0.description).jsonText.dropFirst().dropLast()) }.count
    }

    @Test func aNewConversationSendsFourToolsAndDiscoveryAddsOnlyWhatWasAskedFor() async throws {
        let all = Self.registry()
        // The tools always in front of Sam (memory on the hot path) that this registry holds, and discovery
        let permanent = ToolGroups.always.intersection(Set(all.map(\.name)).union(["discover_tools"]))
        let planning = Set(ToolGroups.groups.first { $0.name == "planning" }!.tools)

        // Turn 1: the model discovers planning, uses one tool, then answers
        let firstTransport = Capture(replies: [SSE.toolCall(id: "a", name: "discover_tools", input: #"{"namespace":"planning"}"#),
                                   SSE.toolCall(id: "b", name: "find_tasks", input: "{}"),
                                   SSE.textReply("Done.")])
        let firstRunner = Self.runner(firstTransport, history: [], all: all)
        let first: [JSONValue] = [["role": "user", "content": "I finished my training. Mark it complete?"]]
        let result = try await firstRunner.run(Self.request(firstRunner, first)) { _ in }
        let sent = firstTransport.requests
        #expect(sent.count == 3)

        // New conversation: the four permanent tools, nothing else described anywhere in the body
        #expect(Self.names(sent[0]) == permanent)
        #expect(Self.describedTools(sent[0], all) == permanent.count - 1)   // discover_tools is built here, not in `all`
        #expect(!sent[0].system.map(\.text).joined().contains("find_tasks"))
        // After discovering planning: the four, and planning's tools only
        #expect(Self.names(sent[1]) == permanent.union(planning))
        #expect(Self.names(sent[2]) == permanent.union(planning))

        // Turn 2: only the tool actually used comes back, not its namespace or what was merely discovered
        let secondTransport = Capture(replies: [SSE.textReply("Anything else?")])
        let secondRunner = Self.runner(secondTransport, history: result.messages, all: all)
        let second = result.messages + [["role": "user", "content": "Thanks."]]
        _ = try await secondRunner.run(Self.request(secondRunner, second)) { _ in }
        #expect(Self.names(secondTransport.requests[0]) == permanent.union(["find_tasks"]))

        // Every provider's own body carries the same tools, and none of them as text
        for sentRequest in [sent[0], sent[1], secondTransport.requests[0]] {
            let toolCount = Self.names(sentRequest).count
            #expect(OpenAIFormat.body(sentRequest, model: "gpt-5", provider: .openai)["tools"]?.array?.count == toolCount)
            #expect(OpenAIResponsesFormat.body(sentRequest, model: "gpt-5")["tools"]?.array?.count == toolCount)
            #expect(ConverseFormat.body(sentRequest, model: "anthropic.claude-opus")["toolConfig"]?["tools"]?.array?.count == toolCount)
            #expect(Self.describedTools(sentRequest, all) <= toolCount)
        }

        // The figures, for the record
        var everything = ChatRunner(transport: firstTransport, tools: all)
        everything.exposure = nil
        let before = ClaudeRequest(model: .opus, maxTokens: 16000, effort: "low",
                                   system: Self.instructions, messages: first,
                                   tools: everything.toolDefinitions(webSearch: true))
        for (label, measured) in [("every tool (before)", before), ("new conversation", sent[0]),
                           ("after discovering planning", sent[1]), ("next turn", secondTransport.requests[0])] {
            if label == "new conversation" {
                for toolDefinition in measured.tools { print("CONTEXT   \(toolDefinition["name"]?.string ?? ""): ~\(toolDefinition.jsonText.count / 4) tokens") }
                print("CONTEXT   system: ~\(Self.instructions.map(\.text).joined().count / 4), messages: ~\(JSONValue.array(measured.messages).jsonText.count / 4)")
            }
            print("CONTEXT \(label): \(measured.tools.count) tools sent, \(Self.describedTools(measured, all)) tool descriptions in the body, ~\(Self.tokens(measured)) input tokens")
        }
    }
}
