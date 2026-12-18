import Foundation
import CryptoKit

// Amazon Bedrock, the way Chronicles uses it: the Converse API on `bedrock-runtime`, which
// works for every Bedrock text model (Claude and the others), signed with the account's
// IAM access keys (or a Bedrock API key). The model is whatever Chronicles has selected.
// As with OpenAI and Gemini, the request is translated on the way out and the streamed
// answer is translated back into Messages API events, so the rest of Smith never knows.

/// Where and how to reach Bedrock.
public struct BedrockCredentials: Sendable, Equatable {
    public var region: String
    public var accessKeyID: String
    public var secretAccessKey: String
    public var sessionToken: String
    /// A Bedrock API key (bearer), used only when there are no access keys.
    public var apiKey: String

    public init(region: String, accessKeyID: String = "", secretAccessKey: String = "", sessionToken: String = "", apiKey: String = "") {
        self.region = region.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accessKeyID = accessKeyID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.secretAccessKey = secretAccessKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sessionToken = sessionToken.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = Self.normalizedAPIKey(apiKey)
    }

    var hasAccessKeys: Bool { !accessKeyID.isEmpty && !secretAccessKey.isEmpty }
    public var isComplete: Bool { Self.isRegion(region) && (hasAccessKeys || !apiKey.isEmpty) }

    /// The region goes into the host name: only a region-shaped value, so it can't point elsewhere.
    static func isRegion(_ candidate: String) -> Bool {
        candidate.range(of: #"^[a-z]{2}(-[a-z]+)+-\d{1,2}$"#, options: .regularExpression) != nil
    }

    /// A pasted key without quotes, a copied "Bearer " or stray spaces.
    static func normalizedAPIKey(_ raw: String) -> String {
        var key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        key = key.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        if key.lowercased().hasPrefix("bearer ") { key = String(key.dropFirst(7)) }
        return key.filter { !$0.isWhitespace }
    }
}

// MARK: signing

/// AWS Signature Version 4, for requests made with IAM access keys.
public enum SigV4 {
    static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")

    static func encode(_ component: String) -> String { component.addingPercentEncoding(withAllowedCharacters: unreserved) ?? component }

    static func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

    static func hmac(_ key: Data, _ message: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: key)))
    }

    /// Adds `x-amz-date`, the session token if any, and `Authorization` to the request.
    public static func sign(_ request: inout URLRequest, body: Data, credentials: BedrockCredentials, service: String, date: Date = Date()) {
        guard let url = request.url, let host = url.host else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let amzDate = formatter.string(from: date)
        let day = String(amzDate.prefix(8))

        var headers = ["host": host, "x-amz-date": amzDate]
        request.setValue(amzDate, forHTTPHeaderField: "x-amz-date")
        if !credentials.sessionToken.isEmpty {
            headers["x-amz-security-token"] = credentials.sessionToken
            request.setValue(credentials.sessionToken, forHTTPHeaderField: "x-amz-security-token")
        }
        let signedHeaderNames = headers.keys.sorted()
        let canonicalHeaders = signedHeaderNames.map { "\($0):\(headers[$0]!)\n" }.joined()
        // Every service but S3 encodes the (already encoded) path once more
        let path = url.path(percentEncoded: true)
        let canonicalPath = path.isEmpty ? "/" : path.split(separator: "/", omittingEmptySubsequences: false).map { encode(String($0)) }.joined(separator: "/")
        let query = (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { (encode($0.name), encode($0.value ?? "")) }.sorted { $0 < $1 }
            .map { name, value in "\(name)=\(value)" }.joined(separator: "&")
        let canonicalRequest = [request.httpMethod ?? "GET", canonicalPath, query, canonicalHeaders, signedHeaderNames.joined(separator: ";"),
                                hex(SHA256.hash(data: body))].joined(separator: "\n")
        let scope = "\(day)/\(credentials.region)/\(service)/aws4_request"
        let toSign = ["AWS4-HMAC-SHA256", amzDate, scope, hex(SHA256.hash(data: Data(canonicalRequest.utf8)))].joined(separator: "\n")
        var key = hmac(Data("AWS4\(credentials.secretAccessKey)".utf8), day)
        for part in [credentials.region, service, "aws4_request"] { key = hmac(key, part) }
        let signature = hex(hmac(key, toSign))
        request.setValue("AWS4-HMAC-SHA256 Credential=\(credentials.accessKeyID)/\(scope), SignedHeaders=\(signedHeaderNames.joined(separator: ";")), Signature=\(signature)",
                     forHTTPHeaderField: "authorization")
    }
}

// MARK: the streamed answer's framing

/// AWS's binary event stream: each message is a length-prefixed frame of headers and a payload.
public struct AWSEventStreamDecoder {
    public struct Message: Equatable {
        public var headers: [String: String]
        public var payload: Data
    }
    private var buffer: [UInt8] = []
    public init() {}

    /// The smallest frame there can be: the 12-byte prelude and the 4-byte checksum.
    static let minimumFrame = 16
    /// Far above anything Bedrock sends in one frame; a length beyond it is not a frame.
    static let maximumFrame = 16 * 1024 * 1024

    public struct BadFrame: Error, Equatable {}

    /// One byte in; a whole message out when it completes. Throws on a frame length no
    /// frame can have (the stream is unreadable from there on, and would otherwise be
    /// buffered without end).
    public mutating func push(_ byte: UInt8) throws -> Message? {
        buffer.append(byte)
        guard buffer.count >= 12 else { return nil }
        let total = Int(Self.bigEndianUInt32(buffer, at: 0))
        guard (Self.minimumFrame...Self.maximumFrame).contains(total) else { throw BadFrame() }
        guard buffer.count >= total else { return nil }
        defer { buffer.removeFirst(total) }
        return Self.parse(Array(buffer[0..<total]))
    }

    public mutating func push(_ bytes: [UInt8]) throws -> [Message] { try bytes.compactMap { try push($0) } }

    static func bigEndianUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        bytes[offset..<offset + 4].reduce(0) { value, byte in value << 8 | UInt32(byte) }
    }

    static func parse(_ frame: [UInt8]) -> Message? {
        guard frame.count >= 16 else { return nil }
        let headersLength = Int(bigEndianUInt32(frame, at: 4))
        let headersEnd = 12 + headersLength
        guard headersEnd <= frame.count - 4 else { return nil }
        var headers: [String: String] = [:]
        var cursor = 12
        while cursor < headersEnd {
            let nameLength = Int(frame[cursor]); cursor += 1
            guard cursor + nameLength < headersEnd else { break }
            let name = String(decoding: frame[cursor..<cursor + nameLength], as: UTF8.self); cursor += nameLength
            let type = frame[cursor]; cursor += 1
            switch type {
            case 0, 1: headers[name] = type == 0 ? "true" : "false"
            case 2: cursor += 1
            case 3: cursor += 2
            case 4: cursor += 4
            case 5, 8: cursor += 8
            case 6, 7:
                guard cursor + 2 <= headersEnd else { return nil }
                let length = Int(frame[cursor]) << 8 | Int(frame[cursor + 1]); cursor += 2
                guard cursor + length <= headersEnd else { return nil }
                if type == 7 { headers[name] = String(decoding: frame[cursor..<cursor + length], as: UTF8.self) }
                cursor += length
            case 9: cursor += 16
            default: return nil
            }
        }
        return Message(headers: headers, payload: Data(frame[headersEnd..<frame.count - 4]))
    }
}

// MARK: request

public enum ConverseFormat {
    /// Claude 5 models take Smith's effort setting.
    static func takesEffort(_ model: String) -> Bool {
        model.range(of: #"claude-(opus|sonnet|haiku|fable|mythos)-5"#, options: .regularExpression) != nil
    }
    static func isClaude(_ model: String) -> Bool { model.contains("anthropic.claude") }

    /// The ConverseStream body for a Messages API request.
    public static func body(_ request: ClaudeRequest, model: String) -> JSONValue {
        let claude = isClaude(model)
        let toolSpecs: [JSONValue] = request.tools.compactMap { tool in
            guard let name = tool["name"]?.string, let schema = tool["input_schema"] else { return nil }
            return ["toolSpec": ["name": .string(name), "description": tool["description"] ?? .string(name), "inputSchema": ["json": schema]]]
        }
        // Converse refuses tool blocks without tools: a request with none carries them as text
        let keepTools = !toolSpecs.isEmpty

        var turns: [(role: String, content: [JSONValue])] = []
        for message in request.messages {
            let role = message["role"]?.string ?? "user"
            let content = blocks(from: message["content"], role: role, keepTools: keepTools, keepReasoning: claude)
            guard !content.isEmpty else { continue }
            let turn = role == "assistant" ? "assistant" : "user"
            // Turns must alternate: back-to-back turns from the same side are joined
            if let last = turns.last, last.role == turn { turns[turns.count - 1].content += content }
            else { turns.append((turn, content)) }
        }
        while turns.first?.role == "assistant" { turns.removeFirst() }

        var system = request.system.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        if let schema = request.jsonSchema {
            system += "\n\nReply with only a JSON object, and no other text, that follows this JSON schema:\n" + schema.jsonText
        }
        var converseBody: [String: JSONValue] = [
            "messages": .array(turns.map { ["role": .string($0.role), "content": .array($0.content)] }),
            // Claude can write long; other models have lower limits
            "inferenceConfig": ["maxTokens": .number(Double(claude ? request.maxTokens : min(request.maxTokens, 4096)))],
        ]
        if !system.isEmpty { converseBody["system"] = [["text": .string(system)]] }
        if keepTools { converseBody["toolConfig"] = ["tools": .array(toolSpecs)] }
        if takesEffort(model) { converseBody["additionalModelRequestFields"] = ["output_config": ["effort": .string(request.effort)]] }
        // The anonymized id, as Chronicles sends it: never a name or email
        if let id = request.userID, !id.isEmpty { converseBody["requestMetadata"] = ["user_id": .string(id)] }
        return .object(converseBody)
    }

    static func blocks(from content: JSONValue?, role: String, keepTools: Bool, keepReasoning: Bool) -> [JSONValue] {
        func text(_ words: String) -> [JSONValue] {
            words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [["text": .string(words)]]
        }
        if let plainContent = content?.string {
            // A note from the app mid-conversation: Converse takes instructions only at the start
            return text(role == "system" ? "(A note from the Smith app, not from them:)\n" + plainContent : plainContent)
        }
        var converseBlocks: [JSONValue] = []
        for block in content?.array ?? [] {
            switch block["type"]?.string {
            case "text":
                let blockText = block["text"]?.string ?? ""
                converseBlocks += text(role == "system" ? "(A note from the Smith app, not from them:)\n" + blockText : blockText)
            case "tool_use":
                if keepTools {
                    converseBlocks.append(["toolUse": ["toolUseId": block["id"] ?? "", "name": block["name"] ?? "", "input": block["input"] ?? [:]]])
                } else {
                    converseBlocks += text("(Used \(block["name"]?.string ?? "a tool").)")
                }
            case "tool_result":
                let result = OpenAIFormat.plainText(block["content"])
                if keepTools {
                    converseBlocks.append(["toolResult": ["toolUseId": block["tool_use_id"] ?? "",
                                               "content": [["text": .string(result.isEmpty ? "(empty)" : result)]],
                                               "status": block["is_error"]?.bool == true ? "error" : "success"]])
                } else {
                    converseBlocks += text(result)
                }
            case "thinking":
                // Claude's reasoning goes back as it came, so a tool call can continue from it
                if keepReasoning, let signature = block["signature"]?.string, !signature.isEmpty {
                    converseBlocks.append(["reasoningContent": ["reasoningText": ["text": block["thinking"] ?? "", "signature": .string(signature)]]])
                }
            case "redacted_thinking":
                if keepReasoning, let data = block["data"]?.string { converseBlocks.append(["reasoningContent": ["redactedContent": .string(data)]]) }
            default:
                break   // Claude's own server tools (web search) have no equivalent here
            }
        }
        return converseBlocks
    }
}

// MARK: streamed answer

/// Turns ConverseStream events into the Messages API events Smith reads.
public struct ConverseStreamTranslator {
    let model: String
    private var started = false
    /// Bedrock's block index → the content block it became, and its kind.
    private var blocks: [Int: (index: Int, kind: String)] = [:]
    private var open: Set<Int> = []
    private var nextIndex = 0
    private var stopReason: String?
    private var usedTools = false
    public private(set) var finished = false
    /// Bedrock said the answer is finished (`messageStop`). A stream that ends without it was cut short.
    public private(set) var reachedEnd = false

    public init(model: String) { self.model = model }

    public mutating func translate(_ type: String, _ payload: JSONValue) -> [SSEEvent] {
        var events: [SSEEvent] = []
        if !started {
            started = true
            events.append(event(["type": "message_start", "message": ["model": .string(model)]]))
        }
        let key = payload["contentBlockIndex"]?.int ?? 0
        switch type {
        case "contentBlockStart":
            if let tool = payload["start"]?["toolUse"] {
                events += start(key, kind: "tool_use", ["type": "tool_use", "id": tool["toolUseId"] ?? .string("call_\(key)"),
                                                    "name": tool["name"] ?? "", "input": [:]])
            }
        case "contentBlockDelta":
            let deltaPayload = payload["delta"] ?? [:]
            if let deltaText = deltaPayload["text"]?.string, !deltaText.isEmpty {
                events += start(key, kind: "text", ["type": "text", "text": ""])
                events.append(delta(key, ["type": "text_delta", "text": .string(deltaText)]))
            }
            if let input = deltaPayload["toolUse"]?["input"]?.string, !input.isEmpty {
                events += start(key, kind: "tool_use", ["type": "tool_use", "id": .string("call_\(key)"), "name": "", "input": [:]])
                events.append(delta(key, ["type": "input_json_delta", "partial_json": .string(input)]))
            }
            if let reasoning = deltaPayload["reasoningContent"] {
                if let redacted = reasoning["redactedContent"]?.string {
                    events += start(key, kind: "redacted_thinking", ["type": "redacted_thinking", "data": .string(redacted)])
                }
                if let reasoningText = reasoning["text"]?.string {
                    events += start(key, kind: "thinking", ["type": "thinking", "thinking": ""])
                    events.append(delta(key, ["type": "thinking_delta", "thinking": .string(reasoningText)]))
                }
                if let signature = reasoning["signature"]?.string {
                    events += start(key, kind: "thinking", ["type": "thinking", "thinking": ""])
                    events.append(delta(key, ["type": "signature_delta", "signature": .string(signature)]))
                }
            }
        case "contentBlockStop":
            if let openedBlock = blocks[key], open.contains(openedBlock.index) {
                open.remove(openedBlock.index)
                events.append(event(["type": "content_block_stop", "index": .number(Double(openedBlock.index))]))
            }
        case "messageStop":
            stopReason = payload["stopReason"]?.string
            reachedEnd = true
        default:
            break
        }
        return events
    }

    /// Closes the open blocks and reports why the answer stopped, in the Messages API's words.
    public mutating func finish() -> [SSEEvent] {
        guard !finished else { return [] }
        finished = true
        let stop = TranslatedStop.reason(refused: stopReason == "guardrail_intervened" || stopReason == "content_filtered",
                                         cutOff: stopReason == "max_tokens" || stopReason == "model_context_window_exceeded",
                                         usedTools: usedTools || stopReason == "tool_use")
        let events = TranslatedStop.closingEvents(started: started, model: model, openBlocks: Array(open), stopReason: stop)
        open = []
        return events
    }

    private mutating func start(_ key: Int, kind: String, _ block: JSONValue) -> [SSEEvent] {
        guard blocks[key] == nil else { return [] }
        let blockIndex = nextIndex; nextIndex += 1
        blocks[key] = (blockIndex, kind)
        open.insert(blockIndex)
        if kind == "tool_use" { usedTools = true }
        return [event(["type": "content_block_start", "index": .number(Double(blockIndex)), "content_block": block])]
    }

    private func delta(_ key: Int, _ deltaBody: JSONValue) -> SSEEvent {
        event(["type": "content_block_delta", "index": .number(Double(blocks[key]?.index ?? 0)), "delta": deltaBody])
    }

    private func event(_ json: JSONValue) -> SSEEvent { OpenAIStreamTranslator.event(json) }
}

// MARK: transport

/// Talks to Amazon Bedrock, and hands back Messages API events.
public struct BedrockTransport: ClaudeTransport {
    let credentials: @Sendable () -> BedrockCredentials?
    let model: @Sendable () -> String?
    let session: URLSession
    let guardrail: AIGuard

    public init(session: URLSession = .shared, guard guardrail: AIGuard = .shared,
                credentials: @escaping @Sendable () -> BedrockCredentials?, model: @escaping @Sendable () -> String?) {
        self.session = session; self.guardrail = guardrail; self.credentials = credentials; self.model = model
    }

    public func stream(_ request: ClaudeRequest) -> AsyncThrowingStream<SSEEvent, Error> {
        GuardedStream.make(request, guardrail: guardrail) { request, emitter in
            guard let bedrockCredentials = credentials(), bedrockCredentials.isComplete else { throw ClaudeError.missingKey }
            guard let chosen = model()?.trimmingCharacters(in: .whitespaces), !chosen.isEmpty else {
                throw ClaudeError.api("Choose an Amazon Bedrock model in Chronicles' AI settings.")
            }
            let model = request.light ? LightModels.bedrock(chosen: chosen) : chosen
            guard let url = URL(string: "https://bedrock-runtime.\(bedrockCredentials.region).amazonaws.com/model/\(SigV4.encode(model))/converse-stream") else {
                throw ClaudeError.malformed
            }
            emitter.asking(model: model)
            let body = try ConverseFormat.body(request, model: model).encoded()

            // Signed afresh for every attempt: the signature carries the time
            let bytes = try await HTTPRetry.bytes(session: session, makeRequest: {
                var urlRequest = URLRequest(url: url)
                urlRequest.httpMethod = "POST"
                urlRequest.timeoutInterval = 600
                urlRequest.setValue("application/json", forHTTPHeaderField: "content-type")
                urlRequest.httpBody = body
                if bedrockCredentials.hasAccessKeys { SigV4.sign(&urlRequest, body: body, credentials: bedrockCredentials, service: "bedrock") }
                else { urlRequest.setValue("Bearer \(bedrockCredentials.apiKey)", forHTTPHeaderField: "authorization") }
                return urlRequest
            }) { status, http, raw, retries in
                // Busy or throttled: as long as asked, or a little longer each time, twice at most.
                // Bedrock throttles with a 429 that names no wait (not a spending limit)
                if let wait = HTTPRetry.politeWait(status: status, response: http, retries: retries, throttlingWithoutRetryAfter: true) {
                    return .retry(after: wait)
                }
                let json = try? JSONValue.parse(raw)
                let message = json?["message"]?.string ?? json?["Message"]?.string ?? String(decoding: raw, as: UTF8.self)
                if status == 400, ContextLimit.isTooLong(message) { return .fail(ClaudeError.conversationTooLong) }
                return .fail(ClaudeError.api(Self.explain(status: status, message: message)))
            }

            var translator = ConverseStreamTranslator(model: model)
            var decoder = AWSEventStreamDecoder()
            for try await byte in bytes {
                let message: AWSEventStreamDecoder.Message?
                do { message = try decoder.push(byte) } catch { throw ClaudeError.malformed }
                guard let frame = message else { continue }
                let payload = (try? JSONValue.parse(frame.payload)) ?? [:]
                if frame.headers[":message-type"] == "exception" || frame.headers[":message-type"] == "error" {
                    let message = payload["message"]?.string ?? payload["Message"]?.string
                        ?? frame.headers[":error-message"] ?? frame.headers[":exception-type"] ?? "Amazon Bedrock stopped the answer."
                    throw ClaudeError.api(Self.explain(status: 0, message: message))
                }
                emitter.send(translator.translate(frame.headers[":event-type"] ?? "", payload))
            }
            // Ended without messageStop: the connection dropped part-way
            guard translator.reachedEnd else { throw ClaudeError.cutShort }
            emitter.send(translator.finish())
        }
    }

    /// Bedrock's answer, in words that say what to do.
    static func explain(status: Int, message: String) -> String {
        let detail = safeDetail(message)
        let lower = detail.lowercased()
        if lower.contains("on-demand throughput") || lower.contains("inference profile") {
            return "This Bedrock model needs a cross-region inference profile. Choose the cross-region entry for it in Chronicles' AI settings."
        }
        if lower.contains("api key format") || lower.contains("pre-defined prefix") {
            return "Amazon Bedrock didn't recognize the API key."
        }
        if status == 401 || status == 403 || lower.contains("security token") || lower.contains("signature") {
            if lower.contains("model") && lower.contains("access") {
                return "No access to this model. Turn it on under Model access in the Amazon Bedrock console. (\(detail))"
            }
            return "Amazon Bedrock didn't accept the AWS keys from Chronicles." + (detail.isEmpty ? "" : " (\(detail))")
        }
        if status == 404 { return "Amazon Bedrock couldn't find this model in this region." + (detail.isEmpty ? "" : " (\(detail))") }
        if status == 429 || lower.contains("throttl") { return "Amazon Bedrock is busy right now. Try again in a moment." }
        return "Amazon Bedrock" + (status > 0 ? " error \(status)" : "") + (detail.isEmpty ? "." : ": \(detail)")
    }

    /// AWS's own message without what must never be shown or logged: a signature error goes on
    /// to spell out the canonical request and the string to sign (with the session token among
    /// the signed headers), so everything from there on is cut, and any session token left is removed.
    static func safeDetail(_ message: String) -> String {
        var detail = message
        for marker in ["the canonical string", "string-to-sign", "string to sign"] {
            if let markerRange = detail.range(of: marker, options: .caseInsensitive) { detail = String(detail[..<markerRange.lowerBound]) }
        }
        detail = detail.replacingOccurrences(of: #"(?i)x-amz-security-token\s*[:=]\s*\S+"#, with: "x-amz-security-token: [removed]",
                                             options: .regularExpression)
        return detail.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: Chronicles' choice

/// The AI selected in Chronicles (Settings → In-App AI): provider, model and keys.
/// Memory only, while Smith is unlocked.
public struct ChroniclesAI: Sendable, Equatable {
    public enum Provider: String, Sendable { case anthropic, bedrock, openai }
    public var provider: Provider
    public var model: String
    /// The Claude or OpenAI key.
    public var apiKey: String
    public var bedrock: BedrockCredentials?

    public init(provider: Provider, model: String, apiKey: String = "", bedrock: BedrockCredentials? = nil) {
        self.provider = provider; self.model = model; self.apiKey = apiKey; self.bedrock = bedrock
    }

    /// Smith's name for the provider.
    public var aiProvider: AIProvider {
        switch provider { case .anthropic: .anthropic; case .bedrock: .bedrock; case .openai: .openai }
    }

    /// Chronicles' setting, when AI is on there and everything its provider needs is filled in.
    public static func from(_ settings: JSONValue?) -> ChroniclesAI? {
        guard let settings, settings["enabled"]?.bool == true else { return nil }
        func field(_ name: String) -> String { settings[name]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let model = field("model")
        switch settings["provider"]?.string ?? "anthropic" {
        case "anthropic":
            let key = field("apiKey")
            return key.isEmpty ? nil : ChroniclesAI(provider: .anthropic, model: model, apiKey: key)
        case "openai":
            let key = field("apiKey")
            return key.isEmpty || model.isEmpty ? nil : ChroniclesAI(provider: .openai, model: model, apiKey: key)
        case "bedrock":
            let bedrockCredentials = BedrockCredentials(region: field("bedrockRegion"), accessKeyID: field("awsAccessKeyId"),
                                           secretAccessKey: field("awsSecretAccessKey"), sessionToken: field("awsSessionToken"),
                                           apiKey: field("bedrockApiKey"))
            return bedrockCredentials.isComplete && !model.isEmpty ? ChroniclesAI(provider: .bedrock, model: model, bedrock: bedrockCredentials) : nil
        default:
            return nil
        }
    }
}
