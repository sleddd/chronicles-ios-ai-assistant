import Foundation

// The request log: what Smith sent to the AI and what came back, kept on this device only
// (sealed under the vault key by the app) and off by default. It records the request as
// Smith builds it (system blocks, messages, tools), before it is put into the shape another
// provider (Bedrock, OpenAI, Gemini) takes; the words are the same, the wrapping differs.
// It answers one question when a reply goes strange: was it in what Smith sent, or not?

/// One part of a request, flattened to readable text.
public struct LoggedPart: Codable, Sendable, Equatable {
    /// "System 1", "Message 3 · user", …
    public var label: String
    public var text: String
    public init(label: String, text: String) { self.label = label; self.text = text }
}

/// One request and its reply.
public struct LoggedExchange: Codable, Sendable, Equatable, Identifiable {
    public var id = UUID()
    public var date = Date()
    /// The model Smith asked for.
    public var requestedModel: String
    /// Every model the stream said answered (more than one after a server-side fallback).
    public var answeredModels: [String] = []
    /// The API switched models mid-call (a `fallback` block arrived).
    public var fallback = false
    public var stopReason: String?
    /// Everything sent: system blocks, then each message, in order.
    public var sent: [LoggedPart]
    /// The reply's text, as streamed.
    public var reply = ""
    /// The request failed (the text of the error).
    public var error: String?

    public init(request: ClaudeRequest) {
        requestedModel = request.model.rawValue
        sent = RequestLog.flatten(request)
    }

    /// The model that wrote the reply: the last one the stream named.
    public var answeredBy: String { answeredModels.last ?? requestedModel }
    /// A different model answered than the one asked for. A dated name for the same
    /// model ("some-model-2026-01-01" for "some-model") is not a different one.
    public var switchedModel: Bool {
        fallback || answeredModels.contains { !$0.isEmpty && !$0.hasPrefix(requestedModel) && !requestedModel.hasPrefix($0) }
    }
}

/// Records exchanges while switched on. One per process; the app turns it on,
/// loads what was saved and saves on every change.
public final class RequestLog: @unchecked Sendable {
    public static let shared = RequestLog()

    private let lock = NSLock()
    /// Held while a change is handed to `onChange`, so two exchanges finishing together
    /// are saved in the order they were recorded (never the older list last).
    private let notifying = NSLock()
    private var on = false
    private var open = true
    private var items: [LoggedExchange] = []
    private var changed: (@Sendable ([LoggedExchange]) -> Void)?
    /// How many exchanges are kept (oldest dropped first).
    public let limit: Int

    public init(limit: Int = 60) { self.limit = limit }

    /// Called after every change, with the whole list (newest first), one change at a
    /// time. Not on the main actor. It must not call back into `record` or `clear`.
    public var onChange: (@Sendable ([LoggedExchange]) -> Void)? {
        get { lock.withLock { changed } }
        set { lock.withLock { changed = newValue } }
    }

    public var isEnabled: Bool {
        get { lock.withLock { on } }
        set { lock.withLock { on = newValue } }
    }

    /// False while the app is locked: nothing is recorded then, whatever `isEnabled` says,
    /// so a request that ends after the lock can't put its prompt back in memory.
    public var isOpen: Bool {
        get { lock.withLock { open } }
        set { lock.withLock { open = newValue } }
    }

    /// Newest first.
    public var exchanges: [LoggedExchange] { lock.withLock { items } }

    public func record(_ e: LoggedExchange) {
        notifying.withLock {
            let (all, tell): ([LoggedExchange]?, (@Sendable ([LoggedExchange]) -> Void)?) = lock.withLock {
                guard on, open else { return (nil, nil) }
                items.insert(e, at: 0)
                if items.count > limit { items.removeLast(items.count - limit) }
                return (items, changed)
            }
            if let all { tell?(all) }
        }
    }

    /// Replaces the list (loading what was saved). Doesn't call `onChange`.
    public func load(_ saved: [LoggedExchange]) {
        lock.withLock { items = Array(saved.prefix(limit)) }
    }

    /// Empties the list. `notify` = save the empty list too (Clear); false when locking.
    public func clear(notify: Bool) {
        notifying.withLock {
            let tell = lock.withLock { items = []; return changed }
            if notify { tell?([]) }
        }
    }

    // MARK: Flattening

    /// The request as readable parts: each system block, then each message's text,
    /// tool calls and results (thinking is left out: it's the model's own, never sent by Smith).
    public static func flatten(_ r: ClaudeRequest) -> [LoggedPart] {
        var parts = r.system.enumerated().map { LoggedPart(label: "System \($0.offset + 1)", text: $0.element.text) }
        for (i, m) in r.messages.enumerated() {
            let role = m["role"]?.string ?? "?"
            parts.append(LoggedPart(label: "Message \(i + 1) · \(role)", text: text(of: m["content"])))
        }
        if !r.tools.isEmpty {
            let names = r.tools.compactMap { $0["name"]?.string }.joined(separator: ", ")
            let described = r.tools.map { t in "\(t["name"]?.string ?? "?"): \(t["description"]?.string ?? "")" }.joined(separator: "\n")
            parts.append(LoggedPart(label: "Tools (\(names))", text: described))
        }
        return parts
    }

    static func text(of content: JSONValue?) -> String {
        guard let content else { return "" }
        if let s = content.string { return s }
        guard let blocks = content.array else { return compact(content) }
        return blocks.compactMap { b -> String? in
            switch b["type"]?.string {
            case "text": return b["text"]?.string
            case "tool_use": return "[tool call \(b["name"]?.string ?? "?")] \(compact(b["input"]))"
            case "tool_result": return "[tool result] \(text(of: b["content"]))"
            case "image": return "[image]"
            case "document": return "[document] \(text(of: b["source"]?["data"]))"
            case "thinking", "redacted_thinking": return nil
            default: return compact(b)
            }
        }.joined(separator: "\n")
    }

    private static func compact(_ v: JSONValue?) -> String {
        guard let v, let d = try? v.encoded() else { return "" }
        return String(decoding: d, as: UTF8.self)
    }
}

/// Follows one streamed reply and fills in the exchange.
public struct RequestLogTap {
    public private(set) var exchange: LoggedExchange
    public init(_ request: ClaudeRequest) { exchange = LoggedExchange(request: request) }

    /// The model the provider is really asked for, when it isn't the request's own
    /// (Bedrock, OpenAI and Gemini use the model chosen for them).
    public mutating func asked(model: String) {
        if !model.isEmpty { exchange.requestedModel = model }
    }

    public mutating func consume(_ e: SSEEvent) {
        guard let json = try? JSONValue.parse(Data(e.data.utf8)) else { return }
        switch json["type"]?.string {
        case "message_start":
            if let m = json["message"]?["model"]?.string { exchange.answeredModels.append(m) }
        case "content_block_start":
            let block = json["content_block"]
            if block?["type"]?.string == "fallback" {
                exchange.fallback = true
                if let m = block?["model"]?.string { exchange.answeredModels.append(m) }
            }
            if block?["type"]?.string == "text", let t = block?["text"]?.string { exchange.reply += t }
        case "content_block_delta":
            if json["delta"]?["type"]?.string == "text_delta" { exchange.reply += json["delta"]?["text"]?.string ?? "" }
        case "message_delta":
            if let r = json["delta"]?["stop_reason"]?.string { exchange.stopReason = r }
        default: break
        }
    }

    public mutating func failed(_ error: Error) {
        exchange.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
    }
}

// MARK: Watch words

/// A watched word found in a reply, and where (if anywhere) it was in what Smith sent.
public struct WatchHit: Sendable, Equatable {
    public var word: String
    /// Times it appears in the reply.
    public var inReply: Int
    /// The parts of the request that contain it ("System 2", "Message 5 · user"). Empty = not sent.
    public var sentIn: [String]
    /// The reply used it and nothing Smith sent contained it.
    public var notSent: Bool { sentIn.isEmpty }
}

public enum RequestLogScan {
    /// Each watch word the reply uses. A word matches at the start of a word, any case,
    /// so "oyster" finds "Oysters" and "fingerprint" finds "fingerprinting".
    public static func scan(_ e: LoggedExchange, words: [String]) -> [WatchHit] {
        var seen = Set<String>()
        return words.compactMap { raw -> WatchHit? in
            let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty, seen.insert(word.lowercased()).inserted,
                  let re = pattern(word) else { return nil }
            let n = count(re, in: e.reply)
            guard n > 0 else { return nil }
            let places = e.sent.filter { count(re, in: $0.text) > 0 }.map(\.label)
            return WatchHit(word: word, inReply: n, sentIn: places)
        }
    }

    static func pattern(_ word: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: "\\b" + NSRegularExpression.escapedPattern(for: word), options: [.caseInsensitive])
    }

    static func count(_ re: NSRegularExpression, in text: String) -> Int {
        re.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }
}
