import Foundation

/// How the companion reads the person right now: their energy and their receptivity, each with
/// where the reading came from. Kept in memory for the conversation only, never in AI Memory.
///
/// One model call does both: it writes its reading first, inside `<conversation_state>`, and
/// then its reply. The block is taken out of the stream before anything is shown or spoken
/// (`StateBlockFilter`) and out of the history; the app keeps the reading here, ages it, and
/// sends it back with the next message.
public struct ConversationState: Equatable, Sendable {
    /// One reading: its value, whether they said it or it was inferred, and how many of their
    /// messages ago the evidence for it came (0: the message just answered).
    public struct Reading: Equatable, Sendable {
        public var value: String
        public var source: Source
        public var age = 0
    }

    public enum Source: String, Sendable {
        case stated, inferred
    }

    /// nil: unknown.
    public var energy: Reading?
    public var receptivity: Reading?

    public init() {}

    static let energyLevels: Set<String> = ["low", "moderate", "high"]
    static let receptivityLevels: Set<String> = ["open", "limited", "closing"]

    /// A reading from evidence further back than this many of their messages is let go.
    static func lasts(_ source: Source) -> Int { source == .stated ? 6 : 2 }
    /// For this many messages, an inference does not overrule the energy they said they have.
    static let statedHolds = 2

    /// As of their new message, before it is sent: each reading a message older, and gone when
    /// it has outlived its evidence, so an expired reading never reaches a reply.
    public func aged() -> ConversationState {
        func age(_ reading: Reading?) -> Reading? {
            guard var reading else { return nil }
            reading.age += 1
            return reading.age > Self.lasts(reading.source) ? nil : reading
        }
        var agedState = self
        agedState.energy = age(energy)
        agedState.receptivity = age(receptivity)
        return agedState
    }

    /// After the reply: the model's reading (the JSON it wrote; nil when none) taken in. Only the
    /// known values and bases count; anything else leaves the reading as it was.
    public func updated(assessment json: String?) -> ConversationState {
        let assessment = json.flatMap { try? JSONValue.parse(Data($0.utf8)) }?.object ?? [:]
        func take(_ key: String, _ levels: Set<String>, _ current: Reading?) -> Reading? {
            let value = assessment[key]?.string?.trimmingCharacters(in: .whitespaces).lowercased()
            let basis = assessment[key + "_basis"]?.string?.trimmingCharacters(in: .whitespaces).lowercased()
            // "carried", or nothing usable: as it was
            guard let value, let source = basis.flatMap(Source.init(rawValue:)) else { return current }
            // Energy they stated recently stands against an inference (receptivity can turn within one
            // message: someone who asked for quiet can come back with a thought of their own)
            if key == "energy", source == .inferred, let current, current.source == .stated, current.age < Self.statedHolds { return current }
            if value == "unknown" { return nil }
            guard levels.contains(value) else { return current }
            // The same inference again doesn't renew it: it keeps its age and fades on time
            if source == .inferred, let current, current.source == .inferred, current.value == value { return current }
            return Reading(value: value, source: source)
        }
        var updatedState = self
        updatedState.energy = take("energy", Self.energyLevels, energy)
        updatedState.receptivity = take("receptivity", Self.receptivityLevels, receptivity)
        return updatedState
    }

    /// The reading as it goes with a message, in the same terms the model writes it.
    public var forModel: String {
        var fields: [String: JSONValue] = [:]
        func put(_ key: String, _ reading: Reading?) {
            fields[key] = .string(reading?.value ?? "unknown")
            guard let reading else { return }
            fields[key + "_basis"] = .string(reading.source.rawValue)
            fields[key + "_messages_ago"] = .number(Double(reading.age))
        }
        put("energy", energy)
        put("receptivity", receptivity)
        let data = (try? JSONValue.object(fields).encoded()) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// For "What was sent": the same, laid out to read.
    public var readable: String {
        guard let parsed = try? JSONValue.parse(Data(forModel.utf8)) else { return forModel }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(parsed)).map { String(decoding: $0, as: UTF8.self) } ?? forModel
    }

    /// The note that goes with their message (from the second message of a conversation on).
    public var note: String {
        "Your previous reading of their energy and receptivity (messages_ago: how many of their messages back the evidence came): " + forModel
    }

    /// With each message, in the note that goes with it: Luna drops the reading once nothing seems
    /// to have changed (40% of replies); this line and the reading kept in the history bring
    /// that to none (2026-12-09, live harness). Sonnet writes it either way.
    public static let reminder = "Begin your reply with your <conversation_state> reading."

    /// How the reading is made, at the end of the system prompt.
    public static let instructions = """
        Conversation assessment

        Before responding, briefly assess the user's current energy and conversational receptivity in the context of the interaction.

        Energy describes their available cognitive and emotional bandwidth. Receptivity describes their openness to conversational engagement. These are independent and may change throughout a conversation.

        Distinguish explicit statements from contextual inferences and previously established readings. When evidence is insufficient, retain uncertainty. Message length alone does not establish energy or receptivity.

        Energy and receptivity evolve independently. Reassess previous readings when new evidence becomes available. Renewed interest or enthusiasm may coexist with low energy. Energy is not a proxy for interest, and a previous reading should not keep you from recognizing renewed engagement.

        Receptivity reflects the user's present willingness to interact. Initiating or resuming conversation constitutes new evidence of receptivity, regardless of an earlier request for quiet or closure.

        Use these readings as contextual awareness rather than behavioral directives.

        Begin your response with a compact assessment between <conversation_state> and </conversation_state>, containing only energy, energy_basis, receptivity and receptivity_basis. Then participate naturally in the conversation.

        Format: {"energy": "low" | "moderate" | "high" | "unknown", "energy_basis": "stated" | "inferred" | "carried", "receptivity": "open" | "limited" | "closing" | "unknown", "receptivity_basis": "stated" | "inferred" | "carried"}. stated: they said so in this message; inferred: this message gives new evidence of it; carried: nothing new about it in this message, the previous reading stands. Earlier evidence does not renew a reading.

        Do not assume low energy means they want filler or for you to be quiet. Avoid shutting down the conversation.
        """
}

/// Takes `<conversation_state>…</conversation_state>` out of streamed text, wherever it falls,
/// and keeps what was inside. Text that might be the start of the tag is held until it's clear.
/// What is inside a block is never passed on: a block whose end tag never comes ends with its
/// JSON (the reply follows it), and one with no JSON end at all is dropped whole. A reading
/// written with no tags at all is taken too, but only at the very start of the reply and only
/// when it is exactly the assessment (its four keys, its values): other JSON is the reply.
/// Only a reply that begins with "{" is held back, and only until its object is complete (or
/// grows past `longest`); any other reply passes straight on.
/// Known limit: JSON the person asks for that is exactly the assessment's schema, at the very
/// start of the reply, can't be told apart from the reading and is taken out. Fixing that needs
/// explicit output framing, not more matching.
public struct StateBlockFilter: Sendable {
    static let open = "<conversation_state>"
    static let close = "</conversation_state>"
    /// Any end tag that starts like ours ("</conversation_t>", "</conversation>").
    static let strayTag = #"</conversation[a-z_]{0,12}>"#
    /// Inside a block longer than this with neither an end tag nor a complete JSON object: dropped.
    static let longest = 1500

    private var buffer = ""
    private var inside = false
    /// Just after a block: the blank space before the reply is dropped, however it arrives.
    private var afterBlock = false
    /// Nothing passed on yet: a bare reading can still be the first thing written.
    private var atStart = true
    /// The last complete block's contents.
    public private(set) var captured: String?

    public init() {}

    /// The text to pass on.
    public mutating func feed(_ text: String) -> String {
        buffer += text
        var passedOn = ""
        while true {
            if inside {
                if let end = buffer.range(of: Self.close) {
                    captured = String(buffer[..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    buffer = String(buffer[end.upperBound...])
                    inside = false
                    afterBlock = true
                    continue
                }
                // No end tag, but the JSON is complete and the reply has begun after it
                if let end = Self.endOfObject(buffer) {
                    var after = buffer[end...].drop(while: \.isWhitespace)
                    // A misspelt end tag ("</conversation_t>") still ends it, and is never shown
                    if after.hasPrefix("</") {
                        guard let closingBracket = after.prefix(Self.close.count + 10).firstIndex(of: ">") else {
                            if after.count < Self.close.count + 10 { return passedOn }   // the tag is still arriving
                            buffer = ""; inside = false; return passedOn
                        }
                        captured = String(buffer[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                        buffer = String(after[after.index(after: closingBracket)...])
                        inside = false
                        afterBlock = true
                        continue
                    }
                    after = after.drop(while: \.isWhitespace)
                    if !after.isEmpty, !Self.close.hasPrefix(after.prefix(Self.close.count)) {
                        captured = String(buffer[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                        buffer = String(after)
                        inside = false
                        continue
                    }
                }
                if buffer.count > Self.longest { buffer = ""; inside = false }
                return passedOn
            }
            // The reply starts after the block: no blank lines in front of it
            if afterBlock {
                buffer = String(buffer.drop(while: \.isWhitespace))
                if buffer.isEmpty { return passedOn }
                afterBlock = false
            }
            // A reading written without its tags, as the very first thing
            if atStart {
                guard let first = buffer.first(where: { !$0.isWhitespace }) else { return passedOn }
                guard first == "{" else { atStart = false; continue }
                guard let end = Self.endOfObject(buffer) else {
                    if buffer.count > Self.longest { atStart = false; continue }
                    return passedOn   // still arriving
                }
                atStart = false
                let object = buffer[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
                if Self.isAssessment(object) {
                    captured = object
                    buffer = String(buffer[end...])
                    afterBlock = true
                }
                continue
            }
            if let start = buffer.range(of: Self.open) {
                passedOn += buffer[..<start.lowerBound]
                buffer = String(buffer[start.upperBound...])
                inside = true
                continue
            }
            // A stray end tag, spelt right or not, is never shown
            if let stray = buffer.range(of: Self.close) ?? buffer.range(of: Self.strayTag, options: .regularExpression) {
                buffer.removeSubrange(stray); continue
            }
            // Hold back a tail that could be a tag beginning
            let keep = Self.partialTagLength(buffer)
            passedOn += buffer.dropLast(keep)
            buffer = String(buffer.suffix(keep))
            return passedOn
        }
    }

    /// The end of a round: whatever is held is passed on. A block left open is taken as far as
    /// its JSON goes; what follows the JSON is the reply.
    public mutating func flush() -> String {
        defer { buffer = ""; inside = false; afterBlock = false; atStart = true }
        guard inside else {
            // A bare reading cut off before its end: never shown
            if atStart, Self.looksLikeAssessment(buffer) { return "" }
            return buffer.replacingOccurrences(of: Self.close, with: "")
        }
        if let end = Self.endOfObject(buffer) {
            captured = String(buffer[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            return String(buffer[end...].drop(while: \.isWhitespace))
        }
        // Text that isn't JSON at all was the reply, written inside the tag by mistake; anything
        // that began as JSON (cut off or malformed) is the assessment, and never shown
        let text = buffer.drop(while: \.isWhitespace)
        return text.hasPrefix("{") ? "" : String(text)
    }

    /// The whole text with any block taken out (for the history).
    public static func strip(_ text: String) -> String {
        var filter = StateBlockFilter()
        return (filter.feed(text) + filter.flush()).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let assessmentValues: [String: Set<String>] = [
        "energy": ConversationState.energyLevels.union(["unknown"]),
        "receptivity": ConversationState.receptivityLevels.union(["unknown"]),
        "energy_basis": Set(["stated", "inferred", "carried"]),
        "receptivity_basis": Set(["stated", "inferred", "carried"]),
    ]

    /// Exactly the assessment: only its keys, energy and receptivity both there, and every value one
    /// it allows. JSON the person asked for (other keys, other values) is not.
    static func isAssessment(_ json: String) -> Bool {
        guard let fields = (try? JSONValue.parse(Data(json.utf8)))?.object, fields["energy"] != nil, fields["receptivity"] != nil else { return false }
        return fields.allSatisfy { key, value in
            guard let allowed = assessmentValues[key], let normalizedValue = value.string?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
            return allowed.contains(normalizedValue)
        }
    }

    /// An unfinished object that so far is only the assessment's keys and values.
    static func looksLikeAssessment(_ buffered: String) -> Bool {
        let text = buffered.drop(while: \.isWhitespace)
        guard text.first == "{", text.contains("\"energy\"") || text.contains("\"receptivity\"") else { return false }
        let keys = text.matches(of: /"([a-z_]+)"\s*:/).map { String($0.1) }
        return keys.allSatisfy { assessmentValues[$0] != nil }
    }

    /// The text starts with a bare reading (for the history).
    static func startsWithAssessment(_ text: String) -> Bool {
        guard let end = endOfObject(text) else { return false }
        return isAssessment(String(text.drop(while: \.isWhitespace)[..<end]))
    }

    /// How many characters at the end of `text` could be the start of either tag.
    static func partialTagLength(_ text: String) -> Int {
        for tagLength in stride(from: min(close.count - 1, text.count), through: 1, by: -1)
        where open.hasPrefix(text.suffix(tagLength)) || close.hasPrefix(text.suffix(tagLength)) {
            return tagLength
        }
        return 0
    }

    /// Just past the first complete JSON object at the start of `text` (after any spaces).
    static func endOfObject(_ text: String) -> String.Index? {
        var depth = 0, inString = false, escaped = false, started = false
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if !started { if character.isWhitespace { index = text.index(after: index); continue }; guard character == "{" else { return nil }; started = true }
            if inString {
                if escaped { escaped = false } else if character == "\\" { escaped = true } else if character == "\"" { inString = false }
            } else if character == "\"" { inString = true }
            else if character == "{" { depth += 1 }
            else if character == "}" { depth -= 1; if depth == 0 { return text.index(after: index) } }
            index = text.index(after: index)
        }
        return nil
    }
}
