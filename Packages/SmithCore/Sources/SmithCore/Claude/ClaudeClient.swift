import Foundation

// Claude over raw HTTPS (Swift has no official Anthropic SDK). Request shapes
// follow the Messages API: POST /v1/messages, anthropic-version 2026-10-21,
// streamed as server-sent events.

public enum ClaudeModel: String, CaseIterable, Codable, Sendable {
    case opus = "claude-opus-5-5"
    case sonnet = "claude-sonnet-5-5"

    public var label: String { self == .opus ? "Claude Opus 5.5" : "Claude Sonnet 5.5" }
}

public struct SystemBlock: Sendable, Equatable {
    public var text: String
    public init(_ text: String) { self.text = text }
}

public struct ClaudeRequest: Sendable {
    public var model: ClaudeModel
    public var maxTokens: Int
    public var effort: String
    public var system: [SystemBlock]
    public var messages: [JSONValue]
    public var tools: [JSONValue]
    /// A JSON schema the reply must follow (structured outputs).
    public var jsonSchema: JSONValue?
    /// Sent as `metadata.user_id`: an anonymized id, never a name or email.
    public var userID: String?
    /// Safety screening requests are left off the refusal ladder.
    public var countsRefusals = true
    /// Mark the request for Anthropic's prompt cache (see `cacheBreakpoint`). Off: the owner took
    /// caching out on purpose (nothing of theirs is kept in the provider's cache), and
    /// ReviewFixTests holds the chat to that. Set it on a request to cache that request.
    public var cachePrompt = false
    /// A small background call (the guidance step before each reply): each provider sends it to its
    /// least expensive model that does the job (`LightModels`), not the one chosen for Sam.
    public var light = false
    public init(model: ClaudeModel, maxTokens: Int = 16000, effort: String = "low",
                system: [SystemBlock], messages: [JSONValue], tools: [JSONValue] = [], jsonSchema: JSONValue? = nil) {
        self.model = model; self.maxTokens = maxTokens; self.effort = effort
        self.system = system; self.messages = messages; self.tools = tools; self.jsonSchema = jsonSchema
    }

    /// Anthropic's prompt cache marker, when `cachePrompt` is on. Two are used (the API allows
    /// four): one on the last system block, which caches the tools and the instructions (the same
    /// every turn of a conversation), and one on the last block of the last message, which caches
    /// the conversation so far for the next step or turn.
    static let cacheBreakpoint: JSONValue = ["type": "ephemeral"]

    public var body: JSONValue {
        var systemBlocks: [JSONValue] = system.map { block in ["type": "text", "text": .string(block.text)] }
        if cachePrompt, let lastIndex = systemBlocks.indices.last, case .object(var lastBlock) = systemBlocks[lastIndex] {
            lastBlock["cache_control"] = Self.cacheBreakpoint
            systemBlocks[lastIndex] = .object(lastBlock)
        }
        var requestBody: [String: JSONValue] = [
            "model": .string(light ? LightModels.anthropic : model.rawValue),
            "max_tokens": .number(Double(maxTokens)),
            "stream": true,
            // Thinking can't be turned off on these models; effort sets its depth.
            "thinking": ["type": "adaptive"],
            "output_config": jsonSchema.map { schema in ["effort": .string(effort), "format": ["type": "json_schema", "schema": schema]] }
                ?? ["effort": .string(effort)],
            "system": .array(systemBlocks),
            "messages": .array(cachePrompt ? Self.markingCacheBreakpoint(messages) : messages),
            // If a safety classifier declines, the API retries on a fallback model in the same call.
            "fallbacks": "default",
        ]
        if !tools.isEmpty { requestBody["tools"] = .array(tools) }
        if let userID, !userID.isEmpty { requestBody["metadata"] = ["user_id": .string(userID)] }
        return .object(requestBody)
    }

    /// The conversation with a cache marker on the last block of its last message that can
    /// carry one (not thinking, not an empty text block). Only the copy sent is marked: the
    /// history kept for the next turn stays as it was, so earlier turns encode the same way.
    static func markingCacheBreakpoint(_ messages: [JSONValue]) -> [JSONValue] {
        guard let lastIndex = messages.indices.last, case .object(var lastMessage) = messages[lastIndex] else { return messages }
        var blocks: [JSONValue]
        if let plainText = lastMessage["content"]?.string {
            guard !plainText.isEmpty else { return messages }
            blocks = [["type": "text", "text": .string(plainText)]]
        } else if let contentBlocks = lastMessage["content"]?.array {
            blocks = contentBlocks
        } else {
            return messages
        }
        let markable = blocks.lastIndex { block in
            switch block["type"]?.string {
            case "thinking", "redacted_thinking": return false
            case "text": return !(block["text"]?.string ?? "").isEmpty
            default: return block.object != nil
            }
        }
        guard let markableIndex = markable, case .object(var markedBlock) = blocks[markableIndex] else { return messages }
        markedBlock["cache_control"] = cacheBreakpoint
        blocks[markableIndex] = .object(markedBlock)
        lastMessage["content"] = .array(blocks)
        var marked = messages
        marked[lastIndex] = .object(lastMessage)
        return marked
    }
}

/// One server-sent event.
public struct SSEEvent: Sendable, Equatable {
    public var event: String
    public var data: String
    public init(event: String, data: String) { self.event = event; self.data = data }
}

/// Sends a request and yields its events. The real one talks to Anthropic;
/// tests use a recording mock to check exactly what would leave the device.
public protocol ClaudeTransport: Sendable {
    func stream(_ request: ClaudeRequest) -> AsyncThrowingStream<SSEEvent, Error>
}

public enum ClaudeError: LocalizedError, Equatable {
    case missingKey
    case http(status: Int, message: String)
    case api(String)
    case refused
    case malformed
    /// The stream ended before the service said the answer was finished (the connection
    /// dropped, say): what arrived is not the whole answer.
    case cutShort
    /// The conversation is longer than the model can read.
    case conversationTooLong
    /// AI is paused or turned off for this person (see AIGuard).
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .missingKey: return "Add an API key in Settings → AI."
        case .http(401, _): return "The AI service didn’t accept the API key. Check it in Settings → AI."
        case .http(let status, let message): return "The AI service returned \(status): \(message)"
        case .api(let message): return message
        case .refused: return "The AI declined that request."
        case .malformed: return "The AI sent a reply I couldn't read."
        case .cutShort: return "The AI's answer was cut short. Try again."
        case .conversationTooLong: return "This conversation has grown too long for me to hold. Tap Done (I'll keep a summary) and start a new one."
        case .unavailable(let reason): return reason
        }
    }
}

public struct URLSessionTransport: ClaudeTransport {
    let apiKey: @Sendable () -> String?
    /// Another key to try once when the first is turned down (401): Smith's own saved
    /// key, when the first came from Chronicles. nil = no other key.
    let fallbackKey: @Sendable () -> String?
    let session: URLSession
    let guardrail: AIGuard

    public init(session: URLSession = .shared, guard guardrail: AIGuard = .shared, apiKey: @escaping @Sendable () -> String?,
                fallbackKey: @escaping @Sendable () -> String? = { nil }) {
        self.session = session; self.apiKey = apiKey; self.fallbackKey = fallbackKey; self.guardrail = guardrail
    }

    public func stream(_ request: ClaudeRequest) -> AsyncThrowingStream<SSEEvent, Error> {
        GuardedStream.make(request, guardrail: guardrail) { request, emitter in
            guard let key = apiKey(), !key.isEmpty else { throw ClaudeError.missingKey }
            var urlRequest = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            urlRequest.httpMethod = "POST"
            urlRequest.timeoutInterval = 600
            urlRequest.setValue("application/json", forHTTPHeaderField: "content-type")
            urlRequest.setValue(key, forHTTPHeaderField: "x-api-key")
            urlRequest.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            urlRequest.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            urlRequest.httpBody = try request.body.encoded()

            var triedFallback = false
            let bytes = try await HTTPRetry.bytes(session: session, makeRequest: { urlRequest }) { status, http, body, retries in
                // The key was turned down: the other key, once, if there is a different one
                if status == 401, !triedFallback, let otherKey = fallbackKey(), !otherKey.isEmpty, otherKey != key {
                    triedFallback = true
                    urlRequest.setValue(otherKey, forHTTPHeaderField: "x-api-key")
                    return .again
                }
                if let wait = HTTPRetry.politeWait(status: status, response: http, retries: retries, alsoBusy: [529]) {
                    return .retry(after: wait)
                }
                let message = (try? JSONValue.parse(body))?["error"]?["message"]?.string ?? String(decoding: body, as: UTF8.self)
                if status == 400, ContextLimit.isTooLong(message) { return .fail(ClaudeError.conversationTooLong) }
                return .fail(ClaudeError.http(status: status, message: message))
            }
            var event = "message"
            for try await line in bytes.lines {
                if line.hasPrefix("event:") {
                    event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                } else if let data = SSELine.data(line) {
                    // The API sends one data line per event; yield right away.
                    emitter.send(SSEEvent(event: event, data: data))
                    event = "message"
                }
            }
        }
    }
}

/// Builds the final content blocks from the stream, and reports text as it arrives.
public struct StreamAccumulator {
    /// Each block as it started. What streams into it afterwards is kept in `streamed`
    /// and joined on when the blocks are read: appending to a string is cheap, where
    /// copying the block for every few characters is not.
    private var started: [Int: [String: JSONValue]] = [:]
    /// Block index → field ("text", "thinking", "signature") → what has streamed in.
    private var streamed: [Int: [String: String]] = [:]
    private var partialJSON: [Int: String] = [:]
    /// Tool calls whose input arrived truncated or invalid; answered with an error, never run.
    public private(set) var invalidToolIDs: Set<String> = []
    public private(set) var stopReason: String?
    public private(set) var model: String?
    /// The service said the answer is finished (`message_stop`, or the stop reason that comes
    /// just before it). A stream that ends without it was cut short.
    public private(set) var reachedEnd = false

    public init() {}

    public enum Output: Equatable { case text(String), blockStarted(type: String, name: String?), none }

    public mutating func consume(_ event: SSEEvent) throws -> Output {
        guard let json = try? JSONValue.parse(Data(event.data.utf8)) else { return .none }
        switch json["type"]?.string {
        case "message_start":
            model = json["message"]?["model"]?.string
        case "content_block_start":
            guard let blockIndex = json["index"]?.int, let block = json["content_block"] else { return .none }
            started[blockIndex] = block.object ?? [:]
            streamed[blockIndex] = nil
            return .blockStarted(type: block["type"]?.string ?? "", name: block["name"]?.string)
        case "content_block_delta":
            guard let blockIndex = json["index"]?.int, let delta = json["delta"], started[blockIndex] != nil else { return .none }
            switch delta["type"]?.string {
            case "text_delta":
                let deltaText = delta["text"]?.string ?? ""
                streamed[blockIndex, default: [:]]["text", default: ""] += deltaText
                return .text(deltaText)
            case "thinking_delta":
                streamed[blockIndex, default: [:]]["thinking", default: ""] += delta["thinking"]?.string ?? ""
            case "signature_delta":
                streamed[blockIndex, default: [:]]["signature", default: ""] += delta["signature"]?.string ?? ""
            case "input_json_delta":
                partialJSON[blockIndex, default: ""] += delta["partial_json"]?.string ?? ""
            case "citations_delta":
                var list = started[blockIndex]?["citations"]?.array ?? []
                if let citation = delta["citation"] { list.append(citation) }
                started[blockIndex]?["citations"] = .array(list)
            default: break
            }
        case "content_block_stop":
            guard let blockIndex = json["index"]?.int, var block = started[blockIndex] else { return .none }
            if let raw = partialJSON[blockIndex] {
                // A truncated or invalid tool input is treated as invalid, never run.
                if raw.isEmpty {
                    block["input"] = .object([:])
                } else if let parsed = try? JSONValue.parse(Data(raw.utf8)), parsed.object != nil {
                    block["input"] = parsed
                } else {
                    block["input"] = .object([:])
                    if let id = block["id"]?.string { invalidToolIDs.insert(id) }
                }
                started[blockIndex] = block
                partialJSON[blockIndex] = nil
            }
        case "message_delta":
            if let reason = json["delta"]?["stop_reason"]?.string { stopReason = reason; reachedEnd = true }
        case "message_stop":
            reachedEnd = true
        case "error":
            throw ClaudeError.api(json["error"]?["message"]?.string ?? "Claude reported an error.")
        default: break
        }
        return .none
    }

    /// Every block so far, by its index, with what has streamed into it.
    public var blocks: [Int: JSONValue] {
        var filledBlocks: [Int: JSONValue] = [:]
        for (blockIndex, block) in started {
            var filledBlock = block
            for (field, more) in streamed[blockIndex] ?? [:] { filledBlock[field] = .string((filledBlock[field]?.string ?? "") + more) }
            filledBlocks[blockIndex] = .object(filledBlock)
        }
        return filledBlocks
    }

    public var content: [JSONValue] {
        let all = blocks
        return all.keys.sorted().compactMap { all[$0] }
    }

    public var text: String {
        content.filter { $0["type"]?.string == "text" }.compactMap { $0["text"]?.string }.joined()
    }

    /// A tool call still open when the answer ended (cut off mid-input): never run.
    public var hasUnfinishedToolInput: Bool { !partialJSON.isEmpty }

    /// Content to send back as the assistant turn. After a mid-output fallback,
    /// model-internal blocks before the last `fallback` block are left out
    /// (the `fallback` block itself stays where it was).
    public var contentForEcho: [JSONValue] {
        let all = content
        guard let boundary = all.lastIndex(where: { $0["type"]?.string == "fallback" }) else { return all }
        let resultIDs = Set(all.compactMap { $0["tool_use_id"]?.string })
        return all.enumerated().compactMap { (position, block) in
            guard position < boundary else { return block }
            switch block["type"]?.string {
            case "text", "fallback": return block
            case "server_tool_use": return resultIDs.contains(block["id"]?.string ?? "") ? block : nil
            case let blockType? where blockType.hasSuffix("_tool_result"): return block
            default: return nil
            }
        }
    }
}
