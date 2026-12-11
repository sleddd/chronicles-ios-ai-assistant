import Foundation
import Testing
@testable import SmithCore

/// Answers requests with scripted HTTP responses, chosen by the request's key (its
/// "authorization" or "x-api-key" header) and path, so tests running at once never share one.
final class ScriptedURLProtocol: URLProtocol, @unchecked Sendable {
    struct Scripted { var status: Int; var headers: [String: String] = [:]; var body: Data }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var scripts: [String: [Scripted]] = [:]
    nonisolated(unsafe) private static var seen: [String: Int] = [:]

    static func script(key: String, path: String, _ responses: [Scripted]) {
        lock.withLock { scripts[key + " " + path] = responses }
    }

    /// How many requests arrived for this key and path.
    static func count(key: String, path: String) -> Int { lock.withLock { seen[key + " " + path] ?? 0 } }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScriptedURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private static func scriptKey(_ request: URLRequest) -> String {
        let key = request.value(forHTTPHeaderField: "x-api-key")
            ?? request.value(forHTTPHeaderField: "authorization")?.replacingOccurrences(of: "Bearer ", with: "") ?? ""
        return key + " " + (request.url?.path ?? "")
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let scriptKey = Self.scriptKey(request)
        let next: Scripted? = Self.lock.withLock {
            Self.seen[scriptKey, default: 0] += 1
            guard var queue = Self.scripts[scriptKey], !queue.isEmpty else { return nil }
            let first = queue.removeFirst()
            // The last answer repeats for any later request
            Self.scripts[scriptKey] = queue.isEmpty ? [first] : queue
            return first
        }
        let scripted = next ?? Scripted(status: 500, body: Data("no script".utf8))
        let response = HTTPURLResponse(url: request.url!, statusCode: scripted.status, httpVersion: "HTTP/1.1", headerFields: scripted.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: scripted.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func ask(_ text: String = "Hello") -> ClaudeRequest {
    ClaudeRequest(model: .opus, system: [SystemBlock("s")], messages: [["role": "user", "content": .string(text)]])
}

private func dataLines(_ chunks: [String]) -> Data { Data(chunks.map { chunk in "data: \(chunk)\n\n" }.joined().utf8) }

/// A tool that only records that it ran.
private struct RecordingMemory: LocalTool {
    let ran: Counter
    var name: String { "memory" }
    var description: String { "" }
    var inputSchema: JSONValue { ["type": "object"] }
    var changesData: Bool { true }
    var readsUntrustedText: Bool { true }
    func changesData(for input: JSONValue) -> Bool { !["search", "read"].contains(input["operation"]?.string ?? "") }
    func readsUntrustedText(for input: JSONValue) -> Bool { ["search", "read"].contains(input["operation"]?.string ?? "") }
    func run(_ input: JSONValue) async throws -> String { ran.bump(); return "done" }
}

/// Streams that end before the service says the answer is finished; the prompt cache markers;
/// trimming a long history; the gate after reading memory; Bedrock's error text; retries.
@Suite struct FixTransportTests {
    // MARK: cut-short streams

    @Test func anAnthropicStreamWithoutItsEndIsCutShortNotAnAnswer() async {
        let cutOff = Array(SSE.textReply("Half an answer.").dropLast(2))
        let runner = ChatRunner(transport: RecordingTransport(replies: [cutOff]), tools: [])
        await #expect(throws: ClaudeError.cutShort) { _ = try await runner.run(ask()) { _ in } }
        let completeRunner = ChatRunner(transport: RecordingTransport(replies: [cutOff]), tools: [])
        await #expect(throws: ClaudeError.cutShort) { _ = try await completeRunner.complete(ask()) }
    }

    @Test func aWholeAnthropicStreamStillAnswers() async throws {
        let runner = ChatRunner(transport: RecordingTransport(replies: [SSE.textReply("All of it.")]), tools: [])
        let result = try await runner.run(ask()) { _ in }
        #expect(result.text == "All of it.")
    }

    @Test func anOpenAIStreamThatStopsWithoutAFinishIsCutShort() async {
        let key = "key-cut-\(UUID().uuidString)"
        ScriptedURLProtocol.script(key: key, path: "/v1beta/openai/chat/completions", [.init(status: 200, body: dataLines([
            #"{"model":"m","choices":[{"delta":{"content":"Half "}}]}"#,
        ]))])
        let transport = OpenAICompatibleTransport(provider: .gemini, session: ScriptedURLProtocol.session(), guard: AIGuard(),
                                                  apiKey: { key }, model: { "m" })
        await #expect(throws: ClaudeError.cutShort) { _ = try await ChatRunner(transport: transport, tools: []).complete(ask()) }
    }

    @Test func anOpenAIStreamWithAFinishOrDoneIsWhole() async throws {
        let key = "key-done-\(UUID().uuidString)"
        ScriptedURLProtocol.script(key: key, path: "/v1beta/openai/chat/completions", [.init(status: 200, body: dataLines([
            #"{"model":"m","choices":[{"delta":{"content":"Whole."}}]}"#, "[DONE]",
        ]))])
        let transport = OpenAICompatibleTransport(provider: .gemini, session: ScriptedURLProtocol.session(), guard: AIGuard(),
                                                  apiKey: { key }, model: { "m" })
        #expect(try await ChatRunner(transport: transport, tools: []).complete(ask()) == "Whole.")
    }

    @Test func translatorsSayWhetherTheEndArrived() {
        var chat = OpenAIStreamTranslator()
        _ = chat.translate(["choices": [["delta": ["content": "Hi"]]]])
        #expect(!chat.reachedEnd)
        _ = chat.translate(["choices": [["delta": [:], "finish_reason": "stop"]]])
        #expect(chat.reachedEnd)

        var responses = OpenAIResponsesTranslator()
        _ = responses.translate(["type": "response.output_text.delta", "delta": "Hi"])
        #expect(!responses.reachedEnd)
        _ = responses.translate(["type": "response.completed"])
        #expect(responses.reachedEnd)

        var converse = ConverseStreamTranslator(model: "m")
        _ = converse.translate("contentBlockDelta", ["delta": ["text": "Hi"]])
        #expect(!converse.reachedEnd)
        _ = converse.translate("messageStop", ["stopReason": "end_turn"])
        #expect(converse.reachedEnd)
    }

    @Test func aBedrockStreamWithoutMessageStopIsCutShort() async {
        let frames = BedrockTests().frame([":event-type": "contentBlockDelta", ":message-type": "event"], #"{"delta":{"text":"Half"}}"#)
        let key = "bedrock-\(UUID().uuidString)"
        let model = "anthropic.claude-test"
        ScriptedURLProtocol.script(key: key, path: "/model/\(model)/converse-stream", [.init(status: 200, body: Data(frames))])
        let transport = BedrockTransport(session: ScriptedURLProtocol.session(), guard: AIGuard(),
                                         credentials: { BedrockCredentials(region: "us-east-1", apiKey: key) }, model: { model })
        await #expect(throws: ClaudeError.cutShort) { _ = try await ChatRunner(transport: transport, tools: []).complete(ask()) }
    }

    // MARK: too long

    @Test func aPromptTooLongIsTheFriendlyMessage() async {
        let key = "anthropic-long-\(UUID().uuidString)"
        ScriptedURLProtocol.script(key: key, path: "/v1/messages", [.init(status: 400, body: Data(
            #"{"type":"error","error":{"type":"invalid_request_error","message":"prompt is too long: 250000 tokens > 200000 maximum"}}"#.utf8))])
        let transport = URLSessionTransport(session: ScriptedURLProtocol.session(), guard: AIGuard(), apiKey: { key })
        await #expect(throws: ClaudeError.conversationTooLong) { _ = try await ChatRunner(transport: transport, tools: []).complete(ask()) }

        let openAIKey = "openai-long-\(UUID().uuidString)"
        ScriptedURLProtocol.script(key: openAIKey, path: "/v1beta/openai/chat/completions", [.init(status: 400, body: Data(
            #"{"error":{"message":"Too long.","code":"context_length_exceeded"}}"#.utf8))])
        let openAI = OpenAICompatibleTransport(provider: .gemini, session: ScriptedURLProtocol.session(), guard: AIGuard(),
                                               apiKey: { openAIKey }, model: { "m" })
        await #expect(throws: ClaudeError.conversationTooLong) { _ = try await ChatRunner(transport: openAI, tools: []).complete(ask()) }
        #expect(ContextLimit.isTooLong("This model's maximum context length is 128000 tokens."))
        #expect(!ContextLimit.isTooLong("Invalid value for 'temperature'."))
    }

    @Test func aLongHistoryLosesItsOldestLookupsFirstAndStaysPaired() {
        let bigResult = String(repeating: "lookup text ", count: 4000)
        var messages: [JSONValue] = []
        for turn in 0..<4 {
            messages.append(["role": "user", "content": .string("Question \(turn)")])
            messages.append(["role": "assistant", "content": [["type": "tool_use", "id": .string("t\(turn)"), "name": "find_tasks", "input": [:]]]])
            messages.append(["role": "user", "content": [["type": "tool_result", "tool_use_id": .string("t\(turn)"), "content": .string(bigResult)]]])
            messages.append(["role": "assistant", "content": "Answered."])
        }
        messages.append(["role": "user", "content": "Latest question"])
        messages.append(["role": "assistant", "content": [["type": "tool_use", "id": "now", "name": "find_tasks", "input": [:]]]])
        messages.append(["role": "user", "content": [["type": "tool_result", "tool_use_id": "now", "content": .string(bigResult)]]])

        let budget = HistoryTrim.estimatedTokens(messages, system: []) - 15_000
        let trimmed = HistoryTrim.trimmed(messages, system: [], budget: budget)
        func result(_ messageIndex: Int) -> String? { trimmed[messageIndex]["content"]?.array?.first?["content"]?.string }
        #expect(result(2) == HistoryTrim.removedNote)
        #expect(result(6) == HistoryTrim.removedNote)
        // Only as many as needed: the later ones and this turn's own stay
        #expect(result(10) == bigResult)
        #expect(result(18) == bigResult)
        // Every call keeps its result, by id
        #expect(trimmed.count == messages.count)
        #expect(trimmed[2]["content"]?.array?.first?["tool_use_id"]?.string == "t0")
        // Under the budget nothing changes
        #expect(HistoryTrim.trimmed(messages, system: [], budget: 10_000_000) == messages)
    }

    // MARK: prompt caching

    @Test func cachingIsOffUnlessAskedFor() {
        let request = ClaudeRequest(model: .opus, system: [SystemBlock("Who to be.")], messages: [["role": "user", "content": "Hi"]])
        #expect(!request.body.jsonText.contains("cache_control"))
    }

    @Test func theRequestMarksTwoCacheBreakpointsWhenAskedTo() throws {
        var request = ClaudeRequest(model: .opus, system: [SystemBlock("Who to be."), SystemBlock(ChatSafety.baseline)], messages: [
            ["role": "user", "content": "Hi"],
            ["role": "assistant", "content": [["type": "thinking", "thinking": "t", "signature": "s"], ["type": "text", "text": "Hello."]]],
            ["role": "user", "content": "What's on today?"],
            ["role": "system", "content": "It is Tuesday."],
        ])
        request.cachePrompt = true
        let body = request.body
        let system = try #require(body["system"]?.array)
        #expect(system[0]["cache_control"] == nil)
        #expect(system[1]["cache_control"]?["type"]?.string == "ephemeral")
        let messages = try #require(body["messages"]?.array)
        // The last message, as blocks, marked; the earlier ones exactly as kept
        #expect(messages[3]["content"]?.array?.last?["cache_control"]?["type"]?.string == "ephemeral")
        #expect(messages[3]["content"]?.array?.last?["text"]?.string == "It is Tuesday.")
        #expect(messages[2]["content"]?.string == "What's on today?")
        #expect(body.jsonText.components(separatedBy: "cache_control").count - 1 == 2)
        // The history itself is never changed
        #expect(request.messages[3]["content"]?.string == "It is Tuesday.")

        // A thinking block is never marked: the last block that can carry one is
        request.messages = [["role": "user", "content": [["type": "tool_result", "tool_use_id": "t1", "content": "x"],
                                                         ["type": "thinking", "thinking": "t", "signature": "s"]]]]
        let marked = try #require(request.body["messages"]?.array?.first?["content"]?.array)
        #expect(marked[0]["cache_control"] != nil)
        #expect(marked[1]["cache_control"] == nil)
    }

    @Test func theSameConversationEncodesTheSameEveryTurn() {
        let messages: [JSONValue] = [["role": "user", "content": "Hi"]]
        var first = ClaudeRequest(model: .opus, system: [SystemBlock("Who to be.")], messages: messages)
        var second = first
        first.cachePrompt = true; second.cachePrompt = true
        #expect(first.body.jsonText == second.body.jsonText)
    }

    // MARK: memory and the gate on changes

    @Test func aMemorySearchIsNotAChangeButGatesALaterChange() async throws {
        let ran = Counter()
        let search = SSE.toolCall(id: "m1", name: "memory", input: #"{"operation":"search","query":"plans"}"#)
        let create = SSE.toolCall(id: "m2", name: "memory", input: #"{"operation":"create","content":"x"}"#)
        let transport = RecordingTransport(replies: [search, create, SSE.textReply("Shall I save it?")])
        let result = try await ChatRunner(transport: transport, tools: [RecordingMemory(ran: ran)]).run(ask()) { _ in }
        // The search ran; the save waited for their go-ahead
        #expect(ran.value == 1)
        #expect(!result.changedData)
        #expect(result.readTheWeb)
        #expect(transport.bodies[2].contains("text from outside this conversation"))
    }

    @Test func aReadOnlyToolTurnsDownChanges() async throws {
        let ran = Counter()
        let readOnly = ReadOnlyTool(RecordingMemory(ran: ran))
        #expect(!readOnly.changesData(for: ["operation": "create"]))
        #expect(try await readOnly.run(["operation": "create", "content": "x"]).hasPrefix("Not done"))
        #expect(ran.value == 0)
        _ = try await readOnly.run(["operation": "search"])
        #expect(ran.value == 1)
    }

    @Test func theMemoryToolSaysPerOperationWhetherItChangesOrReads() {
        let tool = MemoryTool { _ in "" }
        // Looking changes nothing, and (Smith's own notes) doesn't hold later changes for a yes
        #expect(!tool.changesData(for: ["operation": "search"]) && !tool.readsUntrustedText(for: ["operation": "search"]))
        #expect(!tool.changesData(for: ["operation": "read"]) && !tool.readsUntrustedText(for: ["operation": "read"]))
        for operation in ["create", "update", "associate", "remove"] {
            #expect(tool.changesData(for: ["operation": .string(operation)]))
            #expect(!tool.readsUntrustedText(for: ["operation": .string(operation)]))
        }
        // Wrapped to read fresh, it still answers per operation
        let fresh = FreshRead(tool) { "" }
        #expect(!fresh.changesData(for: ["operation": "search"]) && fresh.changesData(for: ["operation": "remove"]))
    }

    // MARK: Bedrock and retries

    @Test func bedrockErrorsNeverCarryTheSigningDetails() {
        let message = """
            The request signature we calculated does not match the signature you provided. Check your AWS Secret Access Key.

            The Canonical String for this request should have been
            'POST
            /model/m/converse-stream

            host:bedrock-runtime.us-east-1.amazonaws.com
            x-amz-date:20261210T000000Z
            x-amz-security-token:SECRETTOKENVALUE
            '

            The String-to-Sign should have been
            'AWS4-HMAC-SHA256'
            """
        let explained = BedrockTransport.explain(status: 403, message: message)
        #expect(explained.contains("didn't accept the AWS keys"))
        #expect(!explained.contains("SECRETTOKENVALUE"))
        #expect(!explained.contains("Canonical"))
        #expect(!explained.contains("String-to-Sign"))
        #expect(!BedrockTransport.safeDetail("bad x-amz-security-token: ABC123 here").contains("ABC123"))
    }

    @Test func bedrockThrottlingWaitsPolitely() {
        #expect(HTTPRetry.politeWait(status: 429, response: nil, retries: 0, throttlingWithoutRetryAfter: true) != nil)
        #expect(HTTPRetry.politeWait(status: 429, response: nil, retries: 0) == nil)
        let longWait = HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 429, httpVersion: nil, headerFields: ["retry-after": "60"])
        #expect(HTTPRetry.politeWait(status: 429, response: longWait, retries: 0, throttlingWithoutRetryAfter: true) == nil)
        let shortWait = HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 429, httpVersion: nil, headerFields: ["retry-after": "4"])
        #expect(HTTPRetry.politeWait(status: 429, response: shortWait, retries: 0, throttlingWithoutRetryAfter: true) == 4)
        #expect(HTTPRetry.politeWait(status: 429, response: nil, retries: HTTPRetry.maxRetries, throttlingWithoutRetryAfter: true) == nil)
    }

    @Test func theReasoningFallbackSpendsNoRetry() async throws {
        let key = "openai-reasoning-\(UUID().uuidString)"
        let model = "gpt-test-\(UUID().uuidString)"
        let refusal = ScriptedURLProtocol.Scripted(status: 400, body: Data(
            #"{"error":{"message":"Function tools with reasoning_effort are not supported."}}"#.utf8))
        ScriptedURLProtocol.script(key: key, path: "/v1/chat/completions", [refusal])
        ScriptedURLProtocol.script(key: key, path: "/v1/responses", [.init(status: 200, body: dataLines([
            #"{"type":"response.output_text.delta","delta":"Fine."}"#, #"{"type":"response.completed"}"#,
        ]))])
        let transport = OpenAICompatibleTransport(provider: .openai, session: ScriptedURLProtocol.session(), guard: AIGuard(),
                                                  apiKey: { key }, model: { model })
        #expect(try await ChatRunner(transport: transport, tools: []).complete(ask()) == "Fine.")
        #expect(ScriptedURLProtocol.count(key: key, path: "/v1/chat/completions") == 1)
        #expect(ScriptedURLProtocol.count(key: key, path: "/v1/responses") == 1)
    }

    // MARK: SSE lines and stop reasons

    @Test func oneReaderForDataLinesAndOneMappingForStops() {
        #expect(SSELine.data("data: {\"a\":1}") == "{\"a\":1}")
        #expect(SSELine.data("event: x") == nil)
        #expect(TranslatedStop.reason(refused: true, cutOff: true, usedTools: true) == "refusal")
        #expect(TranslatedStop.reason(refused: false, cutOff: true, usedTools: true) == "max_tokens")
        #expect(TranslatedStop.reason(refused: false, cutOff: false, usedTools: true) == "tool_use")
        #expect(TranslatedStop.reason(refused: false, cutOff: false, usedTools: false) == "end_turn")
    }
}
