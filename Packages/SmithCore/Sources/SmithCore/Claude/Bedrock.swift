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
    static func isRegion(_ r: String) -> Bool {
        r.range(of: #"^[a-z]{2}(-[a-z]+)+-\d{1,2}$"#, options: .regularExpression) != nil
    }

    /// A pasted key without quotes, a copied "Bearer " or stray spaces.
    static func normalizedAPIKey(_ raw: String) -> String {
        var k = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        k = k.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        if k.lowercased().hasPrefix("bearer ") { k = String(k.dropFirst(7)) }
        return k.filter { !$0.isWhitespace }
    }
}

// MARK: signing

/// AWS Signature Version 4, for requests made with IAM access keys.
public enum SigV4 {
    static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")

    static func encode(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? s }

    static func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

    static func hmac(_ key: Data, _ message: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: key)))
    }

    /// Adds `x-amz-date`, the session token if any, and `Authorization` to the request.
    public static func sign(_ req: inout URLRequest, body: Data, credentials c: BedrockCredentials, service: String, date: Date = Date()) {
        guard let url = req.url, let host = url.host else { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let amzDate = f.string(from: date)
        let day = String(amzDate.prefix(8))

        var headers = ["host": host, "x-amz-date": amzDate]
        req.setValue(amzDate, forHTTPHeaderField: "x-amz-date")
        if !c.sessionToken.isEmpty {
            headers["x-amz-security-token"] = c.sessionToken
            req.setValue(c.sessionToken, forHTTPHeaderField: "x-amz-security-token")
        }
        let signed = headers.keys.sorted()
        let canonicalHeaders = signed.map { "\($0):\(headers[$0]!)\n" }.joined()
        // Every service but S3 encodes the (already encoded) path once more
        let path = url.path(percentEncoded: true)
        let canonicalPath = path.isEmpty ? "/" : path.split(separator: "/", omittingEmptySubsequences: false).map { encode(String($0)) }.joined(separator: "/")
        let query = (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { (encode($0.name), encode($0.value ?? "")) }.sorted { $0 < $1 }
            .map { "\($0.0)=\($0.1)" }.joined(separator: "&")
        let canonicalRequest = [req.httpMethod ?? "GET", canonicalPath, query, canonicalHeaders, signed.joined(separator: ";"),
                                hex(SHA256.hash(data: body))].joined(separator: "\n")
        let scope = "\(day)/\(c.region)/\(service)/aws4_request"
        let toSign = ["AWS4-HMAC-SHA256", amzDate, scope, hex(SHA256.hash(data: Data(canonicalRequest.utf8)))].joined(separator: "\n")
        var key = hmac(Data("AWS4\(c.secretAccessKey)".utf8), day)
        for part in [c.region, service, "aws4_request"] { key = hmac(key, part) }
        let signature = hex(hmac(key, toSign))
        req.setValue("AWS4-HMAC-SHA256 Credential=\(c.accessKeyID)/\(scope), SignedHeaders=\(signed.joined(separator: ";")), Signature=\(signature)",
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
        let total = Int(Self.u32(buffer, 0))
        guard (Self.minimumFrame...Self.maximumFrame).contains(total) else { throw BadFrame() }
        guard buffer.count >= total else { return nil }
        defer { buffer.removeFirst(total) }
        return Self.parse(Array(buffer[0..<total]))
    }

    public mutating func push(_ bytes: [UInt8]) throws -> [Message] { try bytes.compactMap { try push($0) } }

    static func u32(_ b: [UInt8], _ i: Int) -> UInt32 {
        b[i..<i + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }

    static func parse(_ b: [UInt8]) -> Message? {
        guard b.count >= 16 else { return nil }
        let headersLength = Int(u32(b, 4))
        let headersEnd = 12 + headersLength
        guard headersEnd <= b.count - 4 else { return nil }
        var headers: [String: String] = [:]
        var i = 12
        while i < headersEnd {
            let nameLength = Int(b[i]); i += 1
            guard i + nameLength < headersEnd else { break }
            let name = String(decoding: b[i..<i + nameLength], as: UTF8.self); i += nameLength
            let type = b[i]; i += 1
            switch type {
            case 0, 1: headers[name] = type == 0 ? "true" : "false"
            case 2: i += 1
            case 3: i += 2
            case 4: i += 4
            case 5, 8: i += 8
            case 6, 7:
                guard i + 2 <= headersEnd else { return nil }
                let length = Int(b[i]) << 8 | Int(b[i + 1]); i += 2
                guard i + length <= headersEnd else { return nil }
                if type == 7 { headers[name] = String(decoding: b[i..<i + length], as: UTF8.self) }
                i += length
            case 9: i += 16
            default: return nil
            }
        }
        return Message(headers: headers, payload: Data(b[headersEnd..<b.count - 4]))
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
    public static func body(_ r: ClaudeRequest, model: String) -> JSONValue {
        let claude = isClaude(model)
        let toolSpecs: [JSONValue] = r.tools.compactMap { t in
            guard let name = t["name"]?.string, let schema = t["input_schema"] else { return nil }
            return ["toolSpec": ["name": .string(name), "description": t["description"] ?? .string(name), "inputSchema": ["json": schema]]]
        }
        // Converse refuses tool blocks without tools: a request with none carries them as text
        let keepTools = !toolSpecs.isEmpty

        var msgs: [(role: String, content: [JSONValue])] = []
        for m in r.messages {
            let role = m["role"]?.string ?? "user"
            let content = blocks(from: m["content"], role: role, keepTools: keepTools, keepReasoning: claude)
            guard !content.isEmpty else { continue }
            let turn = role == "assistant" ? "assistant" : "user"
            // Turns must alternate: back-to-back turns from the same side are joined
            if let last = msgs.last, last.role == turn { msgs[msgs.count - 1].content += content }
            else { msgs.append((turn, content)) }
        }
        while msgs.first?.role == "assistant" { msgs.removeFirst() }

        var system = r.system.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        if let schema = r.jsonSchema {
            system += "\n\nReply with only a JSON object, and no other text, that follows this JSON schema:\n" + schema.jsonText
        }
        var o: [String: JSONValue] = [
            "messages": .array(msgs.map { ["role": .string($0.role), "content": .array($0.content)] }),
            // Claude can write long; other models have lower limits
            "inferenceConfig": ["maxTokens": .number(Double(claude ? r.maxTokens : min(r.maxTokens, 4096)))],
        ]
        if !system.isEmpty { o["system"] = [["text": .string(system)]] }
        if keepTools { o["toolConfig"] = ["tools": .array(toolSpecs)] }
        if takesEffort(model) { o["additionalModelRequestFields"] = ["output_config": ["effort": .string(r.effort)]] }
        // The anonymized id, as Chronicles sends it: never a name or email
        if let id = r.userID, !id.isEmpty { o["requestMetadata"] = ["user_id": .string(id)] }
        return .object(o)
    }

    static func blocks(from content: JSONValue?, role: String, keepTools: Bool, keepReasoning: Bool) -> [JSONValue] {
        func text(_ s: String) -> [JSONValue] {
            s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [["text": .string(s)]]
        }
        if let s = content?.string {
            // A note from the app mid-conversation: Converse takes instructions only at the start
            return text(role == "system" ? "(A note from the Smith app, not from them:)\n" + s : s)
        }
        var out: [JSONValue] = []
        for b in content?.array ?? [] {
            switch b["type"]?.string {
            case "text":
                let s = b["text"]?.string ?? ""
                out += text(role == "system" ? "(A note from the Smith app, not from them:)\n" + s : s)
            case "tool_use":
                if keepTools {
                    out.append(["toolUse": ["toolUseId": b["id"] ?? "", "name": b["name"] ?? "", "input": b["input"] ?? [:]]])
                } else {
                    out += text("(Used \(b["name"]?.string ?? "a tool").)")
                }
            case "tool_result":
                let result = OpenAIFormat.plainText(b["content"])
                if keepTools {
                    out.append(["toolResult": ["toolUseId": b["tool_use_id"] ?? "",
                                               "content": [["text": .string(result.isEmpty ? "(empty)" : result)]],
                                               "status": b["is_error"]?.bool == true ? "error" : "success"]])
                } else {
                    out += text(result)
                }
            case "thinking":
                // Claude's reasoning goes back as it came, so a tool call can continue from it
                if keepReasoning, let sig = b["signature"]?.string, !sig.isEmpty {
                    out.append(["reasoningContent": ["reasoningText": ["text": b["thinking"] ?? "", "signature": .string(sig)]]])
                }
            case "redacted_thinking":
                if keepReasoning, let data = b["data"]?.string { out.append(["reasoningContent": ["redactedContent": .string(data)]]) }
            default:
                break   // Claude's own server tools (web search) have no equivalent here
            }
        }
        return out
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

    public init(model: String) { self.model = model }

    public mutating func translate(_ type: String, _ p: JSONValue) -> [SSEEvent] {
        var out: [SSEEvent] = []
        if !started {
            started = true
            out.append(event(["type": "message_start", "message": ["model": .string(model)]]))
        }
        let key = p["contentBlockIndex"]?.int ?? 0
        switch type {
        case "contentBlockStart":
            if let tool = p["start"]?["toolUse"] {
                out += start(key, kind: "tool_use", ["type": "tool_use", "id": tool["toolUseId"] ?? .string("call_\(key)"),
                                                    "name": tool["name"] ?? "", "input": [:]])
            }
        case "contentBlockDelta":
            let d = p["delta"] ?? [:]
            if let t = d["text"]?.string, !t.isEmpty {
                out += start(key, kind: "text", ["type": "text", "text": ""])
                out.append(delta(key, ["type": "text_delta", "text": .string(t)]))
            }
            if let input = d["toolUse"]?["input"]?.string, !input.isEmpty {
                out += start(key, kind: "tool_use", ["type": "tool_use", "id": .string("call_\(key)"), "name": "", "input": [:]])
                out.append(delta(key, ["type": "input_json_delta", "partial_json": .string(input)]))
            }
            if let r = d["reasoningContent"] {
                if let redacted = r["redactedContent"]?.string {
                    out += start(key, kind: "redacted_thinking", ["type": "redacted_thinking", "data": .string(redacted)])
                }
                if let t = r["text"]?.string {
                    out += start(key, kind: "thinking", ["type": "thinking", "thinking": ""])
                    out.append(delta(key, ["type": "thinking_delta", "thinking": .string(t)]))
                }
                if let s = r["signature"]?.string {
                    out += start(key, kind: "thinking", ["type": "thinking", "thinking": ""])
                    out.append(delta(key, ["type": "signature_delta", "signature": .string(s)]))
                }
            }
        case "contentBlockStop":
            if let b = blocks[key], open.contains(b.index) {
                open.remove(b.index)
                out.append(event(["type": "content_block_stop", "index": .number(Double(b.index))]))
            }
        case "messageStop":
            stopReason = p["stopReason"]?.string
        default:
            break
        }
        return out
    }

    /// Closes the open blocks and reports why the answer stopped, in the Messages API's words.
    public mutating func finish() -> [SSEEvent] {
        guard !finished else { return [] }
        finished = true
        var out: [SSEEvent] = []
        if !started { out.append(event(["type": "message_start", "message": ["model": .string(model)]])) }
        for i in open.sorted() { out.append(event(["type": "content_block_stop", "index": .number(Double(i))])) }
        open = []
        let stop: String
        switch stopReason {
        case "guardrail_intervened", "content_filtered": stop = "refusal"
        // Cut off by the length limit, perhaps half-way through a tool call: never "tool_use",
        // so a call whose input never finished arriving is not run
        case "max_tokens", "model_context_window_exceeded": stop = "max_tokens"
        case _ where usedTools || stopReason == "tool_use": stop = "tool_use"
        default: stop = "end_turn"
        }
        out.append(event(["type": "message_delta", "delta": ["stop_reason": .string(stop)]]))
        out.append(event(["type": "message_stop"]))
        return out
    }

    private mutating func start(_ key: Int, kind: String, _ block: JSONValue) -> [SSEEvent] {
        guard blocks[key] == nil else { return [] }
        let i = nextIndex; nextIndex += 1
        blocks[key] = (i, kind)
        open.insert(i)
        if kind == "tool_use" { usedTools = true }
        return [event(["type": "content_block_start", "index": .number(Double(i)), "content_block": block])]
    }

    private func delta(_ key: Int, _ d: JSONValue) -> SSEEvent {
        event(["type": "content_block_delta", "index": .number(Double(blocks[key]?.index ?? 0)), "delta": d])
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
            guard let creds = credentials(), creds.isComplete else { throw ClaudeError.missingKey }
            guard let model = model()?.trimmingCharacters(in: .whitespaces), !model.isEmpty else {
                throw ClaudeError.api("Choose an Amazon Bedrock model in Chronicles' AI settings.")
            }
            guard let url = URL(string: "https://bedrock-runtime.\(creds.region).amazonaws.com/model/\(SigV4.encode(model))/converse-stream") else {
                throw ClaudeError.malformed
            }
            emitter.asking(model: model)
            let body = try ConverseFormat.body(request, model: model).encoded()

            // Signed afresh for every attempt: the signature carries the time
            let bytes = try await HTTPRetry.bytes(session: session, makeRequest: {
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.timeoutInterval = 600
                req.setValue("application/json", forHTTPHeaderField: "content-type")
                req.httpBody = body
                if creds.hasAccessKeys { SigV4.sign(&req, body: body, credentials: creds, service: "bedrock") }
                else { req.setValue("Bearer \(creds.apiKey)", forHTTPHeaderField: "authorization") }
                return req
            }) { status, _, raw, retries in
                // Busy or throttled: a little longer each time, twice at most
                if status == 429 || (500...504).contains(status), retries < HTTPRetry.maxRetries {
                    return .retry(after: Double(retries + 1) * 2)
                }
                let json = try? JSONValue.parse(raw)
                let message = json?["message"]?.string ?? json?["Message"]?.string ?? String(decoding: raw, as: UTF8.self)
                return .fail(ClaudeError.api(Self.explain(status: status, message: message)))
            }

            var translator = ConverseStreamTranslator(model: model)
            var decoder = AWSEventStreamDecoder()
            for try await byte in bytes {
                let message: AWSEventStreamDecoder.Message?
                do { message = try decoder.push(byte) } catch { throw ClaudeError.malformed }
                guard let m = message else { continue }
                let payload = (try? JSONValue.parse(m.payload)) ?? [:]
                if m.headers[":message-type"] == "exception" || m.headers[":message-type"] == "error" {
                    let message = payload["message"]?.string ?? payload["Message"]?.string
                        ?? m.headers[":error-message"] ?? m.headers[":exception-type"] ?? "Amazon Bedrock stopped the answer."
                    throw ClaudeError.api(Self.explain(status: 0, message: message))
                }
                emitter.send(translator.translate(m.headers[":event-type"] ?? "", payload))
            }
            emitter.send(translator.finish())
        }
    }

    /// Bedrock's answer, in words that say what to do.
    static func explain(status: Int, message: String) -> String {
        let m = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = m.lowercased()
        if lower.contains("on-demand throughput") || lower.contains("inference profile") {
            return "This Bedrock model needs a cross-region inference profile. Choose the cross-region entry for it in Chronicles' AI settings."
        }
        if lower.contains("api key format") || lower.contains("pre-defined prefix") {
            return "Amazon Bedrock didn't recognize the API key."
        }
        if status == 401 || status == 403 || lower.contains("security token") || lower.contains("signature") {
            if lower.contains("model") && lower.contains("access") {
                return "No access to this model. Turn it on under Model access in the Amazon Bedrock console. (\(m))"
            }
            return "Amazon Bedrock didn't accept the AWS keys from Chronicles." + (m.isEmpty ? "" : " (\(m))")
        }
        if status == 404 { return "Amazon Bedrock couldn't find this model in this region." + (m.isEmpty ? "" : " (\(m))") }
        if status == 429 || lower.contains("throttl") { return "Amazon Bedrock is busy right now. Try again in a moment." }
        return "Amazon Bedrock" + (status > 0 ? " error \(status)" : "") + (m.isEmpty ? "." : ": \(m)")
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
    public static func from(_ cfg: JSONValue?) -> ChroniclesAI? {
        guard let cfg, cfg["enabled"]?.bool == true else { return nil }
        func field(_ k: String) -> String { cfg[k]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let model = field("model")
        switch cfg["provider"]?.string ?? "anthropic" {
        case "anthropic":
            let key = field("apiKey")
            return key.isEmpty ? nil : ChroniclesAI(provider: .anthropic, model: model, apiKey: key)
        case "openai":
            let key = field("apiKey")
            return key.isEmpty || model.isEmpty ? nil : ChroniclesAI(provider: .openai, model: model, apiKey: key)
        case "bedrock":
            let creds = BedrockCredentials(region: field("bedrockRegion"), accessKeyID: field("awsAccessKeyId"),
                                           secretAccessKey: field("awsSecretAccessKey"), sessionToken: field("awsSessionToken"),
                                           apiKey: field("bedrockApiKey"))
            return creds.isComplete && !model.isEmpty ? ChroniclesAI(provider: .bedrock, model: model, bedrock: creds) : nil
        default:
            return nil
        }
    }
}
