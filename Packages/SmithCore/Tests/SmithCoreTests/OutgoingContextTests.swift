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
            return AsyncThrowingStream { c in events.forEach { c.yield($0) }; c.finish() }
        }
    }

    /// The chat's tools as the app registers them (SmithBrain.tools): every one of them.
    static func registry() -> [LocalTool] {
        let ctx = ChroniclesActionContext(writer: { nil }, snapshot: { nil }, topicID: { _ in nil }, hiddenTopicIDs: { [] },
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
            SaveConversationTool(ctx) { [] }, SaveMessageTool(ctx) { [] },
        ]
        var seen = Set<String>()
        return (reads + ChroniclesActionTools.all(ctx, userMessage: "")).filter { seen.insert($0.name).inserted }
    }

    static func runner(_ transport: ClaudeTransport, history: [JSONValue], all: [LocalTool]) -> ChatRunner {
        let ex = ToolExposure.forTurn(history: history, webSearchPossible: true)
        let catalog = Dictionary(all.map { ($0.name, $0.description) }, uniquingKeysWith: { a, _ in a })
        var r = ChatRunner(transport: transport, tools: all + [DiscoverToolsTool(exposure: ex, catalog: catalog)])
        r.exposure = ex
        return r
    }

    static func request(_ r: ChatRunner, _ messages: [JSONValue]) -> ClaudeRequest {
        ClaudeRequest(model: .opus, maxTokens: 16000, effort: "low",
                      system: [SystemBlock(SmithContext.toolAccess)], messages: messages, tools: r.toolDefinitions(webSearch: true))
    }

    static func names(_ r: ClaudeRequest) -> Set<String> { Set(r.tools.compactMap { $0["name"]?.string }) }
    /// Rough input tokens: the serialized body's characters / 4.
    static func tokens(_ r: ClaudeRequest) -> Int { r.body.jsonText.count / 4 }
    /// How many tools' own descriptions appear anywhere in the serialized body.
    static func describedTools(_ r: ClaudeRequest, _ all: [LocalTool]) -> Int {
        let text = r.body.jsonText
        return all.filter { text.contains(JSONValue.string($0.description).jsonText.dropFirst().dropLast()) }.count
    }

    @Test func aNewConversationSendsFourToolsAndDiscoveryAddsOnlyWhatWasAskedFor() async throws {
        let all = Self.registry()
        let permanent: Set<String> = ["discover_tools", "memory", "express", "react"]
        let planning = Set(ToolGroups.groups.first { $0.name == "planning" }!.tools)

        // Turn 1: the model discovers planning, uses one tool, then answers
        let t1 = Capture(replies: [SSE.toolCall(id: "a", name: "discover_tools", input: #"{"namespace":"planning"}"#),
                                   SSE.toolCall(id: "b", name: "find_tasks", input: "{}"),
                                   SSE.textReply("Done.")])
        let r1 = Self.runner(t1, history: [], all: all)
        let first: [JSONValue] = [["role": "user", "content": "I finished my training. Mark it complete?"]]
        let result = try await r1.run(Self.request(r1, first)) { _ in }
        let sent = t1.requests
        #expect(sent.count == 3)

        // New conversation: the four permanent tools, nothing else described anywhere in the body
        #expect(Self.names(sent[0]) == permanent)
        #expect(Self.describedTools(sent[0], all) == permanent.count - 1)   // discover_tools is built here, not in `all`
        #expect(!sent[0].system.map(\.text).joined().contains("find_tasks"))
        // After discovering planning: the four, and planning's tools only
        #expect(Self.names(sent[1]) == permanent.union(planning))
        #expect(Self.names(sent[2]) == permanent.union(planning))

        // Turn 2: only the tool actually used comes back, not its namespace or what was merely discovered
        let t2 = Capture(replies: [SSE.textReply("Anything else?")])
        let r2 = Self.runner(t2, history: result.messages, all: all)
        let second = result.messages + [["role": "user", "content": "Thanks."]]
        _ = try await r2.run(Self.request(r2, second)) { _ in }
        #expect(Self.names(t2.requests[0]) == permanent.union(["find_tasks"]))

        // Every provider's own body carries the same tools, and none of them as text
        for r in [sent[0], sent[1], t2.requests[0]] {
            let n = Self.names(r).count
            #expect(OpenAIFormat.body(r, model: "gpt-5", provider: .openai)["tools"]?.array?.count == n)
            #expect(OpenAIResponsesFormat.body(r, model: "gpt-5")["tools"]?.array?.count == n)
            #expect(ConverseFormat.body(r, model: "anthropic.claude-opus")["toolConfig"]?["tools"]?.array?.count == n)
            #expect(Self.describedTools(r, all) <= n)
        }

        // The figures, for the record
        var everything = ChatRunner(transport: t1, tools: all)
        everything.exposure = nil
        let before = ClaudeRequest(model: .opus, maxTokens: 16000, effort: "low",
                                   system: [SystemBlock(SmithContext.toolAccess)], messages: first,
                                   tools: everything.toolDefinitions(webSearch: true))
        for (label, r) in [("every tool (before)", before), ("new conversation", sent[0]),
                           ("after discovering planning", sent[1]), ("next turn", t2.requests[0])] {
            if label == "new conversation" {
                for t in r.tools { print("CONTEXT   \(t["name"]?.string ?? ""): ~\(t.jsonText.count / 4) tokens") }
                print("CONTEXT   system: ~\(SmithContext.toolAccess.count / 4), messages: ~\(JSONValue.array(r.messages).jsonText.count / 4)")
            }
            print("CONTEXT \(label): \(r.tools.count) tools sent, \(Self.describedTools(r, all)) tool descriptions in the body, ~\(Self.tokens(r)) input tokens")
        }
    }
}
