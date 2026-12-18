import Foundation
import NaturalLanguage

/// Nothing personal reaches an AI provider: names (theirs and other people's), places,
/// organizations, phone numbers, emails, street addresses, dates of birth (their year kept) and
/// identifying numbers become stable placeholders ("[Person 2]", "[Place 1]") before anything is
/// sent, and are put back on this device in what comes back: the reply as it streams, and a tool's
/// input before the tool runs (so what is saved to Chronicles has the real name).
///
/// A placeholder stands for the same thing every time, so the model can keep track of who is who.
/// Found by: the names Smith already knows (theirs, the people in their memory), Apple's on-device
/// name tagger, and patterns for contact details and numbers. Never replaced: what Smith keeps on
/// purpose (the companion's name, their medications, symptoms, topics…: `keep`).
public final class PrivacyShield: @unchecked Sendable {
    public static let shared = PrivacyShield()

    public enum Kind: String, CaseIterable, Sendable {
        case person = "Person", place = "Place", organization = "Organization", phone = "Phone", email = "Email"
        case address = "Address", identifier = "ID", birthDate = "Birth date"
    }

    private let lock = NSLock()
    /// Lower-cased real text → its placeholder.
    private var placeholderFor: [String: String] = [:]
    /// Placeholder → the real text, as it was first written.
    private var realFor: [String: String] = [:]
    private var counts: [Kind: Int] = [:]
    /// Names known ahead of time, by kind.
    private var known: [(text: String, kind: Kind)] = []
    /// Words never replaced, lower-cased.
    private var keep: Set<String> = []
    /// Text already sent → what was sent for it: the same text always goes out the same way, so
    /// earlier turns reach the provider byte for byte as before.
    private var sentFor: [String: String] = [:]
    /// A reply as they saw it (restored) → as the model wrote it, and a tool call's input as the
    /// model wrote it, by the call's id: sent back exactly as the model wrote them.
    private var wroteFor: [String: String] = [:]
    private var toolInputFor: [String: JSONValue] = [:]
    private static let memoryLimit = 4000

    public init() {}

    /// Always kept: what isn't anyone's personal information.
    static let alwaysKept: Set<String> = ["smith", "chronicles", "apple", "apple health", "apple intelligence", "claude", "openai",
                                          "gemini", "bedrock", "ai memory", "anthropic", "google", "amazon", "luna", "haiku", "sonnet", "opus"]

    /// What Smith knows about them that tells the shield what to look for and what to leave:
    /// `people` (their name, the people in their life), `places` and `organizations` known to be
    /// theirs, and `keep` (the companion's name, their medications, symptoms, conditions, topics…).
    public func update(people: [String], places: [String] = [], organizations: [String] = [], keep: [String]) {
        let kept = Set(keep.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }).union(Self.alwaysKept)
        func clean(_ list: [String], _ kind: Kind) -> [(String, Kind)] {
            list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.count >= 2 && !kept.contains($0.lowercased()) }.map { ($0, kind) }
        }
        // Each person's full name and each part of it ("Dana Reyes", "Dana")
        let names = people.flatMap { name -> [String] in
            let parts = name.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0.count >= 2 }
            return [name] + (parts.count > 1 ? parts : [])
        }
        let list = (clean(names, .person) + clean(places, .place) + clean(organizations, .organization))
            .sorted { $0.0.count > $1.0.count }
        lock.withLock {
            self.keep = kept
            self.known = list
        }
    }

    /// People named in their own notes (their memory of the people in their life), found by the tagger.
    public static func names(in texts: [String]) -> [String] {
        var found: [String] = []
        for text in texts {
            tagged(text).filter { $0.kind == .person }.forEach { found.append($0.text) }
        }
        return Array(Set(found))
    }

    // MARK: going out

    /// The note at the head of every request, so the model uses placeholders as written.
    public static let note = """
    Names, places, organizations and contact details are replaced with placeholders such as [Person 2] or [Place 1] \
    before anything reaches you. Each placeholder always means the same one. Use them exactly as written, brackets \
    included, whenever you mean them, and never guess or invent who or where they are.
    """

    /// The request with everything personal replaced. Thinking and provider search results are left
    /// as they are; a reply or tool call the model wrote earlier goes back exactly as it wrote it.
    public func shielded(_ request: ClaudeRequest) -> ClaudeRequest {
        var shielded = request
        shielded.system = [SystemBlock(Self.note)] + request.system.map { SystemBlock(scrub($0.text)) }
        shielded.messages = request.messages.map(shieldMessage)
        return shielded
    }

    private func shieldMessage(_ message: JSONValue) -> JSONValue {
        guard case .object(var fields) = message else { return message }
        let fromModel = fields["role"]?.string == "assistant"
        if let text = fields["content"]?.string {
            fields["content"] = .string(fromModel ? (lock.withLock { wroteFor[text] } ?? scrub(text)) : scrub(text))
        } else if let blocks = fields["content"]?.array {
            fields["content"] = .array(blocks.map { shieldBlock($0, fromModel: fromModel) })
        }
        return .object(fields)
    }

    private func shieldBlock(_ block: JSONValue, fromModel: Bool) -> JSONValue {
        guard case .object(var fields) = block else { return block }
        switch fields["type"]?.string {
        case "text":
            let text = fields["text"]?.string ?? ""
            fields["text"] = .string(fromModel ? (lock.withLock { wroteFor[text] } ?? scrub(text)) : scrub(text))
        case "tool_use":
            if let id = fields["id"]?.string, let written = lock.withLock({ toolInputFor[id] }) { fields["input"] = written }
            else if let input = fields["input"] { fields["input"] = scrubStrings(input) }
        case "tool_result":
            if let text = fields["content"]?.string { fields["content"] = .string(scrub(text)) }
            else if let parts = fields["content"]?.array {
                fields["content"] = .array(parts.map { part in
                    guard part["type"]?.string == "text", case .object(var partFields) = part else { return part }
                    partFields["text"] = .string(scrub(part["text"]?.string ?? ""))
                    return .object(partFields)
                })
            }
        default:
            // Thinking, provider search results, images: as they are
            break
        }
        return .object(fields)
    }

    func scrubStrings(_ value: JSONValue) -> JSONValue {
        switch value {
        case .string(let text): return .string(scrub(text))
        case .array(let list): return .array(list.map(scrubStrings))
        case .object(let object): return .object(object.mapValues(scrubStrings))
        default: return value
        }
    }

    /// Text with everything personal replaced. The same text always comes out the same.
    public func scrub(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        if let sent = lock.withLock({ sentFor[text] }) { return sent }
        var scrubbed = text
        // Patterns first: contact details and numbers
        scrubbed = replaceBirthDates(scrubbed)
        for (pattern, kind, caseInsensitive) in Self.patterns { scrubbed = replace(pattern, kind, in: scrubbed, caseInsensitive: caseInsensitive) }
        // Then the names known ahead of time, longest first
        let (knownNames, kept) = lock.withLock { (known, keep) }
        for (name, kind) in knownNames {
            scrubbed = replace(#"(?<![\p{L}\[])"# + NSRegularExpression.escapedPattern(for: name) + #"(?![\p{L}])"#, kind, in: scrubbed, caseInsensitive: true)
        }
        // Then whatever the tagger finds as a name, place or organization
        for found in Self.tagged(scrubbed) where !kept.contains(found.text.lowercased()) && !Self.insidePlaceholder(found.range, of: scrubbed) {
            if found.text.split(whereSeparator: \.isWhitespace).allSatisfy({ kept.contains($0.lowercased()) }) { continue }
            scrubbed = replace(#"(?<![\p{L}\[])"# + NSRegularExpression.escapedPattern(for: found.text) + #"(?![\p{L}])"#, found.kind, in: scrubbed, caseInsensitive: false)
        }
        lock.withLock {
            if sentFor.count > Self.memoryLimit { sentFor.removeAll() }
            sentFor[text] = scrubbed
        }
        return scrubbed
    }

    /// Contact details and numbers: (pattern, kind, case-insensitive).
    static let patterns: [(String, Kind, Bool)] = [
        (#"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, .email, true),
        (#"(?<![\d-])(?:\+?1[ .-]?)?\(?\d{3}\)?[ .-]\d{3}[ .-]\d{4}(?![\d-])"#, .phone, false),
        (#"\b\d{3}-\d{2}-\d{4}\b"#, .identifier, false),
        // Card numbers: 13 to 19 digits, in groups or not
        (#"\b(?:\d[ -]?){12,18}\d\b"#, .identifier, false),
        // Record, patient, member, policy and insurance numbers (an id has a digit in it)
        (#"(?<=\b(?:MRN|mrn|record|patient|member|policy|group|subscriber|insurance|medicare|medicaid|account)(?: (?:id|ID|number|no\.?|#))?[: #]{1,3})(?=[A-Z-]*\d)[A-Z0-9][A-Z0-9-]{3,}"#, .identifier, false),
        // Street addresses: a number, capitalised words and a street word, with any unit
        (#"\b\d{1,6} (?:[A-Z][\w'.-]* ){1,4}(?:Street|St|Avenue|Ave|Road|Rd|Boulevard|Blvd|Lane|Ln|Drive|Dr|Court|Ct|Way|Place|Pl|Terrace|Parkway|Pkwy|Highway|Hwy|Circle|Cir)\b\.?(?:,? (?:Apt|Apartment|Suite|Ste|Unit|#)\.? ?[\w-]+)?"#, .address, false),
        (#"\bP\.? ?O\.? Box \d+"#, .address, true),
        // Any other long run of digits
        (#"\b\d{7,}\b"#, .identifier, false),
    ]

    private func replace(_ pattern: String, _ kind: Kind, in text: String, caseInsensitive: Bool) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else { return text }
        var result = text
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let found = String(result[range])
            if Self.insidePlaceholder(range, of: result) { continue }
            result.replaceSubrange(range, with: placeholder(for: found, kind))
        }
        return result
    }

    /// A date of birth becomes a placeholder that keeps its year: "[Birth date 1, 1985]".
    private func replaceBirthDates(_ text: String) -> String {
        let date = #"(\d{1,2}[/.-]\d{1,2}[/.-](\d{4})|(\d{4})-\d{1,2}-\d{1,2}|[A-Za-z]{3,9}\.? \d{1,2},? (\d{4})|\d{1,2} [A-Za-z]{3,9},? (\d{4}))"#
        guard let expression = try? NSRegularExpression(pattern: #"\b(?:DOB|D\.O\.B\.?|date of birth|birth ?date|born(?: on)?)\s*[:\-]?\s*"# + date,
                                                        options: [.caseInsensitive]) else { return text }
        var result = text
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let dateRange = Range(match.range(at: 1), in: result) else { continue }
            let year = (2...5).compactMap { Range(match.range(at: $0), in: result).map { String(result[$0]) } }.first ?? ""
            let found = String(result[dateRange])
            let marker = placeholder(for: found, .birthDate)
            result.replaceSubrange(dateRange, with: year.isEmpty ? marker : String(marker.dropLast()) + ", \(year)]")
        }
        return result
    }

    private func placeholder(for real: String, _ kind: Kind) -> String {
        lock.withLock {
            let key = real.lowercased()
            if let existing = placeholderFor[key] { return existing }
            let number = (counts[kind] ?? 0) + 1
            counts[kind] = number
            let marker = "[\(kind.rawValue) \(number)]"
            placeholderFor[key] = marker
            realFor[marker.lowercased()] = real
            return marker
        }
    }

    /// Whether this part of the text is (in) a placeholder already.
    static func insidePlaceholder(_ range: Range<String.Index>, of text: String) -> Bool {
        let target = NSRange(range, in: text)
        return placeholderPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).contains { match in
            NSIntersectionRange(match.range, target).length > 0
        }
    }

    /// Names, places and organizations Apple's tagger finds (on this device).
    static func tagged(_ text: String) -> [(text: String, kind: Kind, range: Range<String.Index>)] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var found: [(String, Kind, Range<String.Index>)] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, range in
            let kind: Kind? = switch tag {
            case .personalName?: .person
            case .placeName?: .place
            case .organizationName?: .organization
            default: nil
            }
            let word = String(text[range])
            // Placeholders themselves ("Person 2") and single letters are not names
            if let kind, word.count >= 2, !Kind.allCases.contains(where: { word.hasPrefix($0.rawValue + " ") }) { found.append((word, kind, range)) }
            return true
        }
        return found
    }

    // MARK: coming back

    static let placeholderPattern = try! NSRegularExpression(
        pattern: #"\[(Person|Place|Organization|Phone|Email|Address|ID|Birth date) (\d+)(?:, \d{4})?\]"#, options: [.caseInsensitive])

    /// Text with the placeholders put back.
    public func restore(_ text: String) -> String {
        guard text.contains("[") else { return text }
        var result = text
        for match in Self.placeholderPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: result), let kindRange = Range(match.range(at: 1), in: result),
                  let numberRange = Range(match.range(at: 2), in: result) else { continue }
            let key = "[\(result[kindRange].lowercased()) \(result[numberRange])]"
            let real = lock.withLock { realFor[key] }
            if let real { result.replaceSubrange(range, with: real) }
        }
        return result
    }

    func restoreStrings(_ value: JSONValue) -> JSONValue {
        switch value {
        case .string(let text): return .string(restore(text))
        case .array(let list): return .array(list.map(restoreStrings))
        case .object(let object): return .object(object.mapValues(restoreStrings))
        default: return value
        }
    }

    /// What the model wrote, kept so it goes back exactly as written.
    func remember(reply restored: String, written: String) {
        guard restored != written else { return }
        lock.withLock {
            if wroteFor.count > Self.memoryLimit { wroteFor.removeAll() }
            wroteFor[restored] = written
        }
    }

    func remember(toolID: String, input: JSONValue) {
        lock.withLock {
            if toolInputFor.count > Self.memoryLimit { toolInputFor.removeAll() }
            toolInputFor[toolID] = input
        }
    }

    /// Forgets every placeholder (Smith locked, or erased).
    public func forget() {
        lock.withLock {
            placeholderFor = [:]; realFor = [:]; counts = [:]; sentFor = [:]; wroteFor = [:]; toolInputFor = [:]
        }
    }
}

/// Wraps a provider: what goes out is shielded, what comes back is restored.
public struct ShieldedTransport: ClaudeTransport {
    let inner: ClaudeTransport
    let shield: PrivacyShield

    public init(_ inner: ClaudeTransport, shield: PrivacyShield = .shared) { self.inner = inner; self.shield = shield }

    public func stream(_ request: ClaudeRequest) -> AsyncThrowingStream<SSEEvent, Error> {
        let upstream = inner.stream(shield.shielded(request))
        let shield = shield
        return AsyncThrowingStream { continuation in
            let task = Task {
                var restorer = StreamRestorer(shield: shield)
                do {
                    for try await event in upstream {
                        for restored in restorer.events(for: event) { continuation.yield(restored) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Puts the placeholders back in a reply as it streams: text a little behind (a placeholder can
/// arrive in two pieces), a tool's input whole, just before its block ends.
struct StreamRestorer {
    let shield: PrivacyShield
    private var kinds: [Int: String] = [:]
    private var toolIDs: [Int: String] = [:]
    private var written: [Int: String] = [:]
    private var pending: [Int: String] = [:]
    private var restored: [Int: String] = [:]
    private var toolInput: [Int: String] = [:]
    /// The longest a placeholder can be.
    static let longestPlaceholder = 32

    init(shield: PrivacyShield) { self.shield = shield }

    mutating func events(for event: SSEEvent) -> [SSEEvent] {
        guard let json = try? JSONValue.parse(Data(event.data.utf8)), let index = json["index"]?.int else { return [event] }
        switch json["type"]?.string {
        case "content_block_start":
            kinds[index] = json["content_block"]?["type"]?.string
            toolIDs[index] = json["content_block"]?["id"]?.string
            return [event]
        case "content_block_delta":
            switch json["delta"]?["type"]?.string {
            case "text_delta" where kinds[index] == "text":
                let text = json["delta"]?["text"]?.string ?? ""
                written[index, default: ""] += text
                pending[index, default: ""] += text
                let ready = takeReady(index)
                return ready.isEmpty ? [] : [delta(index, text: ready)]
            case "input_json_delta" where kinds[index] == "tool_use":
                toolInput[index, default: ""] += json["delta"]?["partial_json"]?.string ?? ""
                return []
            default:
                return [event]
            }
        case "content_block_stop":
            var out: [SSEEvent] = []
            if kinds[index] == "text" {
                let rest = shield.restore(pending[index] ?? "")
                pending[index] = nil
                restored[index, default: ""] += rest
                if !rest.isEmpty { out.append(delta(index, text: rest)) }
                shield.remember(reply: restored[index] ?? "", written: written[index] ?? "")
            } else if kinds[index] == "tool_use", let raw = toolInput[index] {
                var inputText = raw
                if let parsed = try? JSONValue.parse(Data(raw.utf8)), parsed.object != nil {
                    if let id = toolIDs[index] { shield.remember(toolID: id, input: parsed) }
                    inputText = shield.restoreStrings(parsed).jsonText
                }
                out.append(SSEEvent(event: "content_block_delta", data: JSONValue.object([
                    "type": "content_block_delta", "index": .number(Double(index)),
                    "delta": ["type": "input_json_delta", "partial_json": .string(inputText)]]).jsonText))
            }
            return out + [event]
        default:
            return [event]
        }
    }

    /// The pending text that can go now: all of it, except a "[" that may still be opening a placeholder.
    private mutating func takeReady(_ index: Int) -> String {
        let text = pending[index] ?? ""
        var cut = text.endIndex
        if let open = text.lastIndex(of: "["), !text[open...].contains("]"), text.distance(from: open, to: text.endIndex) < Self.longestPlaceholder {
            cut = open
        }
        let ready = shield.restore(String(text[..<cut]))
        pending[index] = String(text[cut...])
        restored[index, default: ""] += ready
        return ready
    }

    private func delta(_ index: Int, text: String) -> SSEEvent {
        SSEEvent(event: "content_block_delta", data: JSONValue.object([
            "type": "content_block_delta", "index": .number(Double(index)),
            "delta": ["type": "text_delta", "text": .string(text)]]).jsonText)
    }
}
