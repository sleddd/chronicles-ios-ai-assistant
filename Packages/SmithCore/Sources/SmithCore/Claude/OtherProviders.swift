import Foundation
import os

// OpenAI and Gemini, alongside Claude. Smith keeps everything in the Messages API's shape
// (requests, content blocks, streamed events); for these two, the request is translated to
// the Chat Completions format on the way out and the streamed answer is translated back into
// Messages API events on the way in, so the rest of Smith never knows the difference.
// Gemini is reached through Google's OpenAI-compatible endpoint, so one translator serves both.

/// Which AI writes Smith's replies.
public enum AIProvider: String, CaseIterable, Codable, Sendable {
    case anthropic, openai, gemini
    /// Only through Chronicles' AI settings (its region, keys and model).
    case bedrock

    /// The ones Smith can be set up with on its own; Bedrock comes from Chronicles.
    public static let ownChoices: [AIProvider] = [.anthropic, .openai, .gemini]

    /// What the person sees: "Sent to Claude", "Sent to OpenAI", "Sent to Gemini".
    public var name: String {
        switch self { case .anthropic: "Claude"; case .openai: "OpenAI"; case .gemini: "Gemini"; case .bedrock: "Amazon Bedrock" }
    }
    /// Who receives what's sent.
    public var company: String {
        switch self { case .anthropic: "Anthropic"; case .openai: "OpenAI"; case .gemini: "Google"; case .bedrock: "Amazon Web Services" }
    }
    /// Claude's own web search, or OpenAI's (through its Responses API).
    public var hasWebSearch: Bool { self == .anthropic || self == .openai }

    var chatURL: URL? {
        switch self {
        case .anthropic, .bedrock: nil
        case .openai: URL(string: "https://api.openai.com/v1/chat/completions")
        case .gemini: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
        }
    }
    var modelsURL: URL? {
        switch self {
        case .anthropic, .bedrock: nil
        case .openai: URL(string: "https://api.openai.com/v1/models")
        case .gemini: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai/models")
        }
    }
}

// MARK: request

public enum OpenAIFormat {
    /// The Chat Completions body for a Messages API request.
    /// `noReasoning`: asks for no reasoning. Some OpenAI models refuse function tools on
    /// this endpoint unless reasoning is off; the transport sets it after such a refusal.
    public static func body(_ request: ClaudeRequest, model: String, provider: AIProvider, noReasoning: Bool = false) -> JSONValue {
        var chatMessages: [JSONValue] = []
        let system = request.system.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        if !system.isEmpty { chatMessages.append(["role": "system", "content": .string(system)]) }
        for message in request.messages { chatMessages += messages(from: message, provider: provider) }
        if provider == .gemini { chatMessages = mergingUserTurns(chatMessages) }

        var chatBody: [String: JSONValue] = ["model": .string(model), "messages": .array(chatMessages), "stream": true]
        let functions = request.tools.compactMap(function(from:))
        if !functions.isEmpty { chatBody["tools"] = .array(functions) }
        if noReasoning { chatBody["reasoning_effort"] = "none" }
        // How hard to think, as Smith asks for it. Left out, OpenAI uses the model's default: every request
        // without tools (summaries, wrap-ups, memory upkeep) ran at the default instead of Smith's "low".
        // With tools, a model that won't combine the two refuses, and the transport retries on the
        // Responses API, which takes both.
        else if provider == .openai, ["none", "low", "medium", "high"].contains(request.effort) { chatBody["reasoning_effort"] = .string(request.effort) }
        if let schema = request.jsonSchema {
            chatBody["response_format"] = ["type": "json_schema", "json_schema": ["name": "reply", "schema": schema]]
        }
        if provider == .openai, supportsExplicitPromptCaching(model) {
            // Explicit-only mode with no breakpoints opts out of implicit caching.
            chatBody["prompt_cache_options"] = ["mode": "explicit"]
        }
        // OpenAI's per-person id for its abuse checks: anonymized, never a name or email
        if provider == .openai, let id = request.userID, !id.isEmpty { chatBody["safety_identifier"] = .string(id) }
        return .object(chatBody)
    }

    /// Chat Completions exposes the cache mode option on GPT-5.6 and later.
    private static func supportsExplicitPromptCaching(_ model: String) -> Bool {
        guard model.hasPrefix("gpt-") else { return false }
        let version = model.dropFirst("gpt-".count).prefix { $0 != "-" }.split(separator: ".")
        guard let major = version.first.flatMap({ Int($0) }) else { return false }
        let minor = version.dropFirst().first.flatMap { Int($0) } ?? 0
        return (major, minor) >= (5, 6)
    }

    /// One Messages API message as one or more Chat Completions messages.
    static func messages(from message: JSONValue, provider: AIProvider) -> [JSONValue] {
        let role = message["role"]?.string ?? "user"
        let content = message["content"]
        switch role {
        case "system":
            let text = plainText(content)
            guard !text.isEmpty else { return [] }
            // Gemini takes instructions only at the start: a note mid-conversation goes in as
            // a user turn, marked as coming from the app
            return provider == .gemini
                ? [["role": "user", "content": .string("(A note from the Smith app, not from them:)\n" + text)]]
                : [["role": "system", "content": .string(text)]]
        case "assistant":
            if let plainContent = content?.string { return plainContent.isEmpty ? [] : [["role": "assistant", "content": .string(plainContent)]] }
            let blocks = content?.array ?? []
            let text = blocks.filter { $0["type"]?.string == "text" }.compactMap { $0["text"]?.string }.joined()
            let calls: [JSONValue] = blocks.filter { $0["type"]?.string == "tool_use" }.map { block in
                ["id": block["id"] ?? "", "type": "function",
                 "function": ["name": block["name"] ?? "", "arguments": .string((block["input"] ?? [:]).jsonText)]]
            }
            if calls.isEmpty { return text.isEmpty ? [] : [["role": "assistant", "content": .string(text)]] }
            return [["role": "assistant", "content": text.isEmpty ? .null : .string(text), "tool_calls": .array(calls)]]
        default:
            if let plainContent = content?.string { return [["role": "user", "content": .string(plainContent)]] }
            let blocks = content?.array ?? []
            // Tool answers come first: they must follow the assistant's tool calls directly
            var chatMessages: [JSONValue] = blocks.filter { $0["type"]?.string == "tool_result" }.map { block in
                ["role": "tool", "tool_call_id": block["tool_use_id"] ?? "", "content": .string(plainText(block["content"]))]
            }
            let text = blocks.filter { $0["type"]?.string == "text" }.compactMap { $0["text"]?.string }.joined(separator: "\n")
            if !text.isEmpty { chatMessages.append(["role": "user", "content": .string(text)]) }
            return chatMessages
        }
    }

    /// A local tool as a function. Claude's own server tools (web search) have no equivalent and are left out.
    static func function(from tool: JSONValue) -> JSONValue? {
        guard let name = tool["name"]?.string, let schema = tool["input_schema"] else { return nil }
        return ["type": "function",
                "function": ["name": .string(name), "description": tool["description"] ?? "", "parameters": schema]]
    }

    /// Text from a string, or from text blocks.
    static func plainText(_ content: JSONValue?) -> String {
        if let text = content?.string { return text }
        return (content?.array ?? []).compactMap { $0["text"]?.string }.joined(separator: "\n")
    }

    /// Back-to-back user turns joined into one (Gemini expects turns to alternate).
    static func mergingUserTurns(_ chatMessages: [JSONValue]) -> [JSONValue] {
        var merged: [JSONValue] = []
        for message in chatMessages {
            if message["role"]?.string == "user", let previous = merged.last, previous["role"]?.string == "user",
               let previousText = previous["content"]?.string, let messageText = message["content"]?.string {
                merged[merged.count - 1] = ["role": "user", "content": .string(previousText + "\n\n" + messageText)]
            } else {
                merged.append(message)
            }
        }
        return merged
    }
}

// MARK: streamed answer

/// Turns Chat Completions stream chunks into the Messages API events Smith reads.
public struct OpenAIStreamTranslator {
    private var started = false
    private var textIndex: Int?
    private var nextIndex = 0
    /// The provider's tool-call index → the content block it became.
    private var toolBlocks: [Int: Int] = [:]
    private var refused = false
    private var finishReason: String?
    public private(set) var finished = false
    /// The service said the answer is finished: a finish reason, or the stream's `[DONE]`.
    /// A stream that ends without either was cut short.
    public private(set) var reachedEnd = false

    public init() {}

    /// The stream's closing `data: [DONE]` line arrived.
    public mutating func markDone() { reachedEnd = true }

    public mutating func translate(_ chunk: JSONValue) -> [SSEEvent] {
        var events: [SSEEvent] = []
        if let message = chunk["error"]?["message"]?.string ?? chunk["error"]?.string {
            events.append(Self.event(["type": "error", "error": ["message": .string(message)]]))
            return events
        }
        if !started {
            started = true
            events.append(Self.event(["type": "message_start", "message": ["model": chunk["model"] ?? ""]]))
        }
        guard let choice = chunk["choices"]?.array?.first else { return events }
        let delta = choice["delta"] ?? [:]
        if let text = delta["content"]?.string, !text.isEmpty {
            if textIndex == nil {
                textIndex = nextIndex; nextIndex += 1
                events.append(Self.event(["type": "content_block_start", "index": .number(Double(textIndex!)),
                                       "content_block": ["type": "text", "text": ""]]))
            }
            events.append(Self.event(["type": "content_block_delta", "index": .number(Double(textIndex!)),
                                   "delta": ["type": "text_delta", "text": .string(text)]]))
        }
        if let refusal = delta["refusal"]?.string, !refusal.isEmpty { refused = true }
        for (position, call) in (delta["tool_calls"]?.array ?? []).enumerated() {
            let key = call["index"]?.int ?? position
            if toolBlocks[key] == nil {
                let blockIndex = nextIndex; nextIndex += 1
                toolBlocks[key] = blockIndex
                events.append(Self.event(["type": "content_block_start", "index": .number(Double(blockIndex)),
                                       "content_block": ["type": "tool_use", "id": call["id"] ?? .string("call_\(blockIndex)"),
                                                         "name": call["function"]?["name"] ?? "", "input": [:]]]))
            }
            if let arguments = call["function"]?["arguments"]?.string, !arguments.isEmpty, let blockIndex = toolBlocks[key] {
                events.append(Self.event(["type": "content_block_delta", "index": .number(Double(blockIndex)),
                                       "delta": ["type": "input_json_delta", "partial_json": .string(arguments)]]))
            }
        }
        if let reason = choice["finish_reason"]?.string { finishReason = reason; reachedEnd = true }
        return events
    }

    /// Closes the open blocks and reports why the answer stopped, in the Messages API's words.
    public mutating func finish() -> [SSEEvent] {
        guard !finished else { return [] }
        finished = true
        // Some providers say "stop" even with tool calls: the calls decide
        let stop = TranslatedStop.reason(refused: refused || finishReason == "content_filter", cutOff: finishReason == "length",
                                         usedTools: !toolBlocks.isEmpty)
        return TranslatedStop.closingEvents(started: started, model: "", openBlocks: [textIndex].compactMap { $0 } + toolBlocks.values,
                                            stopReason: stop)
    }

    static func event(_ json: JSONValue) -> SSEEvent {
        SSEEvent(event: json["type"]?.string ?? "message", data: json.jsonText)
    }
}

// MARK: transport

/// Talks to OpenAI or Gemini, and hands back Messages API events.
public struct OpenAICompatibleTransport: ClaudeTransport {
    let provider: AIProvider
    let apiKey: @Sendable () -> String?
    let model: @Sendable () -> String?
    let session: URLSession
    let guardrail: AIGuard

    public init(provider: AIProvider, session: URLSession = .shared, guard guardrail: AIGuard = .shared,
                apiKey: @escaping @Sendable () -> String?, model: @escaping @Sendable () -> String?) {
        self.provider = provider; self.session = session; self.guardrail = guardrail; self.apiKey = apiKey; self.model = model
    }

    public func stream(_ request: ClaudeRequest) -> AsyncThrowingStream<SSEEvent, Error> {
        GuardedStream.make(request, guardrail: guardrail) { request, emitter in
            guard let key = apiKey(), !key.isEmpty else { throw ClaudeError.missingKey }
            // The chosen model (OpenAI with none chosen: Luna); the guidance step on OpenAI always Luna
            var chosen = model()?.trimmingCharacters(in: .whitespaces) ?? ""
            if chosen.isEmpty, provider == .openai { chosen = LightModels.openAI }
            guard !chosen.isEmpty else { throw ClaudeError.api("Choose a \(provider.name) model in Settings.") }
            let model = request.light ? LightModels.otherProvider(provider, chosen: chosen) : chosen
            guard let url = provider.chatURL else { throw ClaudeError.malformed }
            emitter.asking(model: model)
            var urlRequest = URLRequest(url: url)
            urlRequest.httpMethod = "POST"
            urlRequest.timeoutInterval = 600
            urlRequest.setValue("application/json", forHTTPHeaderField: "content-type")
            urlRequest.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
            urlRequest.httpBody = try OpenAIFormat.body(request, model: model, provider: provider).encoded()
            // The fallback for a model that refuses tools with reasoning on Chat Completions: on OpenAI,
            // its Responses API (which takes both); elsewhere, the same request with reasoning off
            var fallback = urlRequest
            let responsesAPI = provider == .openai
            if responsesAPI {
                fallback.url = OpenAIResponsesFormat.url
                fallback.httpBody = try OpenAIResponsesFormat.body(request, model: model).encoded()
            } else {
                fallback.httpBody = try OpenAIFormat.body(request, model: model, provider: provider, noReasoning: true).encoded()
            }
            // Web search on OpenAI is the Responses API's own tool: a request offering it goes there directly
            let offersWebSearch = request.tools.contains { ($0["type"]?.string ?? "").hasPrefix("web_search") }
            let useFallback = OSAllocatedUnfairLock(initialState: responsesAPI && (ResponsesModels.needs(model) || offersWebSearch))
            let primaryRequest = urlRequest, fallbackRequest = fallback

            let bytes = try await HTTPRetry.bytes(session: session, makeRequest: { useFallback.withLock { $0 } ? fallbackRequest : primaryRequest }) { status, http, body, retries in
                if let wait = HTTPRetry.politeWait(status: status, response: http, retries: retries) { return .retry(after: wait) }
                let parsed = try? JSONValue.parse(body)
                let errorDetail = parsed?["error"] ?? parsed?.array?.first?["error"]
                let message = errorDetail?["message"]?.string ?? String(decoding: body, as: UTF8.self)
                // "Function tools with reasoning_effort are not supported…": asked again, once, the
                // other way (a different request, not a retry of this one: no retry is spent on it)
                if status == 400, message.contains("reasoning_effort"), !useFallback.withLock({ $0 }) {
                    useFallback.withLock { $0 = true }
                    if responsesAPI { ResponsesModels.remember(model) }
                    return .again
                }
                if status == 400, ContextLimit.isTooLong(message, code: errorDetail?["code"]?.string) {
                    return .fail(ClaudeError.conversationTooLong)
                }
                return .fail(ClaudeError.http(status: status, message: message))
            }

            if responsesAPI && useFallback.withLock({ $0 }) {
                var translator = OpenAIResponsesTranslator()
                for try await line in bytes.lines {
                    guard let data = SSELine.data(line), let event = try? JSONValue.parse(Data(data.utf8)) else { continue }
                    emitter.send(translator.translate(event))
                }
                // Ended without "completed" or "incomplete": the connection dropped part-way
                guard translator.reachedEnd else { throw ClaudeError.cutShort }
                emitter.send(translator.finish())
                return
            }
            var translator = OpenAIStreamTranslator()
            for try await line in bytes.lines {
                guard let data = SSELine.data(line) else { continue }
                if data == "[DONE]" { translator.markDone(); break }
                guard let chunk = try? JSONValue.parse(Data(data.utf8)) else { continue }
                emitter.send(translator.translate(chunk))
            }
            // Ended without a finish reason or [DONE]: the connection dropped part-way
            guard translator.reachedEnd else { throw ClaudeError.cutShort }
            emitter.send(translator.finish())
        }
    }
}

// MARK: models

public enum AIModelList {
    /// The chat models this key can use, newest names first. Image, audio, embedding and other
    /// models that can't hold a conversation are left out.
    public static func fetch(_ provider: AIProvider, key: String, session: URLSession = .shared) async throws -> [String] {
        guard let url = provider.modelsURL else { return [] }
        var urlRequest = URLRequest(url: url)
        urlRequest.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
        let (data, response) = try await session.data(for: urlRequest)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let message = (try? JSONValue.parse(data))?["error"]?["message"]?.string ?? String(decoding: data, as: UTF8.self)
            throw ClaudeError.http(status: status, message: message)
        }
        let ids = (try JSONValue.parse(data))["data"]?.array?.compactMap { $0["id"]?.string } ?? []
        return chatModels(ids)
    }

    static let notChat = ["embed", "whisper", "tts", "dall-e", "image", "imagen", "veo", "audio", "realtime",
                          "moderation", "transcribe", "aqa", "babbage", "davinci", "computer-use", "sora"]

    public static func chatModels(_ ids: [String]) -> [String] {
        let names = ids.map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 }
            .filter { id in !notChat.contains { id.lowercased().contains($0) } }
        return Array(Set(names)).sorted(by: >)
    }
}
