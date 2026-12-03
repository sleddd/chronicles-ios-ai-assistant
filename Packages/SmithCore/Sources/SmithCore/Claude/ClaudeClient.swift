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
    /// Put a cache breakpoint after this block.
    public var cache: Bool
    public init(_ text: String, cache: Bool = false) { self.text = text; self.cache = cache }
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
    /// Cache the conversation so far as well as the system blocks (automatic caching: the
    /// API puts the breakpoint on the last block and moves it along as the conversation
    /// grows). For a conversation that will be sent again, turn after turn and tool round
    /// after tool round; left off for one-off requests, which would only pay to write it.
    public var cacheHistory = false

    public init(model: ClaudeModel, maxTokens: Int = 16000, effort: String = "low",
                system: [SystemBlock], messages: [JSONValue], tools: [JSONValue] = [], jsonSchema: JSONValue? = nil) {
        self.model = model; self.maxTokens = maxTokens; self.effort = effort
        self.system = system; self.messages = messages; self.tools = tools; self.jsonSchema = jsonSchema
    }

    public var body: JSONValue {
        var o: [String: JSONValue] = [
            "model": .string(model.rawValue),
            "max_tokens": .number(Double(maxTokens)),
            "stream": true,
            // Thinking can't be turned off on these models; effort sets its depth.
            "thinking": ["type": "adaptive"],
            "output_config": jsonSchema.map { ["effort": .string(effort), "format": ["type": "json_schema", "schema": $0]] }
                ?? ["effort": .string(effort)],
            "system": .array(system.map { b in
                var block: [String: JSONValue] = ["type": "text", "text": .string(b.text)]
                if b.cache { block["cache_control"] = ["type": "ephemeral"] }
                return .object(block)
            }),
            "messages": .array(messages),
            // If a safety classifier declines, the API retries on a fallback model in the same call.
            "fallbacks": "default",
        ]
        if !tools.isEmpty { o["tools"] = .array(tools) }
        // At most four breakpoints in all: the automatic one is left out if the system blocks use them up
        if cacheHistory, system.filter(\.cache).count < 4 { o["cache_control"] = ["type": "ephemeral"] }
        if let userID, !userID.isEmpty { o["metadata"] = ["user_id": .string(userID)] }
        return .object(o)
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
    /// AI is paused or turned off for this person (see AIGuard).
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .missingKey: return "Add an API key in Settings → AI."
        case .http(401, _): return "The AI service didn’t accept the API key. Check it in Settings → AI."
        case .http(let status, let message): return "The AI service returned \(status): \(message)"
        case .api(let m): return m
        case .refused: return "The AI declined that request."
        case .malformed: return "The AI sent a reply I couldn't read."
        case .unavailable(let m): return m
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
            var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            req.httpMethod = "POST"
            req.timeoutInterval = 600
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            req.httpBody = try request.body.encoded()

            var triedFallback = false
            let bytes = try await HTTPRetry.bytes(session: session, makeRequest: { req }) { status, http, body, retries in
                // The key was turned down: the other key, once, if there is a different one
                if status == 401, !triedFallback, let other = fallbackKey(), !other.isEmpty, other != key {
                    triedFallback = true
                    req.setValue(other, forHTTPHeaderField: "x-api-key")
                    return .again
                }
                if let wait = HTTPRetry.politeWait(status: status, response: http, retries: retries, alsoBusy: [529]) {
                    return .retry(after: wait)
                }
                let message = (try? JSONValue.parse(body))?["error"]?["message"]?.string ?? String(decoding: body, as: UTF8.self)
                return .fail(ClaudeError.http(status: status, message: message))
            }
            var event = "message", data = ""
            for try await line in bytes.lines {
                if line.hasPrefix("event:") {
                    event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                } else if line.hasPrefix("data:") {
                    data += line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    // The API sends one data line per event; yield right away.
                    emitter.send(SSEEvent(event: event, data: data))
                    event = "message"; data = ""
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

    public init() {}

    public enum Output: Equatable { case text(String), blockStarted(type: String, name: String?), none }

    public mutating func consume(_ e: SSEEvent) throws -> Output {
        guard let json = try? JSONValue.parse(Data(e.data.utf8)) else { return .none }
        switch json["type"]?.string {
        case "message_start":
            model = json["message"]?["model"]?.string
        case "content_block_start":
            guard let i = json["index"]?.int, let block = json["content_block"] else { return .none }
            started[i] = block.object ?? [:]
            streamed[i] = nil
            return .blockStarted(type: block["type"]?.string ?? "", name: block["name"]?.string)
        case "content_block_delta":
            guard let i = json["index"]?.int, let d = json["delta"], started[i] != nil else { return .none }
            switch d["type"]?.string {
            case "text_delta":
                let t = d["text"]?.string ?? ""
                streamed[i, default: [:]]["text", default: ""] += t
                return .text(t)
            case "thinking_delta":
                streamed[i, default: [:]]["thinking", default: ""] += d["thinking"]?.string ?? ""
            case "signature_delta":
                streamed[i, default: [:]]["signature", default: ""] += d["signature"]?.string ?? ""
            case "input_json_delta":
                partialJSON[i, default: ""] += d["partial_json"]?.string ?? ""
            case "citations_delta":
                var list = started[i]?["citations"]?.array ?? []
                if let c = d["citation"] { list.append(c) }
                started[i]?["citations"] = .array(list)
            default: break
            }
        case "content_block_stop":
            guard let i = json["index"]?.int, var block = started[i] else { return .none }
            if let raw = partialJSON[i] {
                // A truncated or invalid tool input is treated as invalid, never run.
                if raw.isEmpty {
                    block["input"] = .object([:])
                } else if let parsed = try? JSONValue.parse(Data(raw.utf8)), parsed.object != nil {
                    block["input"] = parsed
                } else {
                    block["input"] = .object([:])
                    if let id = block["id"]?.string { invalidToolIDs.insert(id) }
                }
                started[i] = block
                partialJSON[i] = nil
            }
        case "message_delta":
            if let r = json["delta"]?["stop_reason"]?.string { stopReason = r }
        case "error":
            throw ClaudeError.api(json["error"]?["message"]?.string ?? "Claude reported an error.")
        default: break
        }
        return .none
    }

    /// Every block so far, by its index, with what has streamed into it.
    public var blocks: [Int: JSONValue] {
        var out: [Int: JSONValue] = [:]
        for (i, block) in started {
            var b = block
            for (field, more) in streamed[i] ?? [:] { b[field] = .string((b[field]?.string ?? "") + more) }
            out[i] = .object(b)
        }
        return out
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
        return all.enumerated().compactMap { (i, b) in
            guard i < boundary else { return b }
            switch b["type"]?.string {
            case "text", "fallback": return b
            case "server_tool_use": return resultIDs.contains(b["id"]?.string ?? "") ? b : nil
            case let t? where t.hasSuffix("_tool_result"): return b
            default: return nil
            }
        }
    }
}
