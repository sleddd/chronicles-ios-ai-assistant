import Foundation

/// A readable summary of AI Memory, for Settings and for the start of a conversation. It is
/// derived from the memories, never a record of its own: each section remembers which
/// memories it was written from (and their fingerprint), and is shown only while those are
/// unchanged. A change, a correction or a deletion makes the section stale until it is
/// written again, so nothing removed from memory lives on in the summary.
public enum MemorySummary {
    public enum Section: String, Codable, CaseIterable, Sendable {
        case background, personality, interests, preferences, interaction, endeavors, circumstances, shared, companion

        public func title(name: String) -> String {
            switch self {
            case .background: "Background"
            case .personality: "Personality and values"
            case .interests: "Interests"
            case .preferences: "Preferences"
            case .interaction: "Conversation"
            case .endeavors: "Current endeavors"
            case .circumstances: "Ongoing circumstances"
            case .shared: "Shared experiences"
            case .companion: "\(name)'s interests and perspectives"
            }
        }

        /// The title in front of the companion, saying whose it is: `user` is their name
        /// (nil: "the user"); the companion is "you".
        public func contextTitle(user: String?) -> String {
            let whose = user.map { "\($0)'s" } ?? "The user's"
            let them = user ?? "the user"
            switch self {
            case .background: return "\(whose) background"
            case .personality: return "\(whose) personality and values"
            case .interests: return "\(whose) interests"
            case .preferences: return "\(whose) preferences"
            case .interaction: return "How \(them) likes conversation to go"
            case .endeavors: return "\(whose) current endeavors"
            case .circumstances: return "\(whose) ongoing circumstances"
            case .shared: return "Shared experiences between you and \(them)"
            case .companion: return "Your own interests and perspectives"
            }
        }

        /// What the section covers, for the writer.
        var covers: String {
            switch self {
            case .background: "who they are: personal and professional history, expertise, formative experiences"
            case .personality: "their character, values, principles and perspectives"
            case .interests: "subjects and activities they care about"
            case .preferences: "established likes and dislikes"
            case .interaction: "how they like conversation to go: tone, words, humour, boundaries, initiative"
            case .endeavors: "projects and undertakings now under way, and where they stand"
            case .circumstances: "current situations, events still unfolding, and unfinished matters"
            case .shared: "experiences, discussions and developments the two of them share"
            case .companion: "the companion's own developing interests, views and ideas"
            }
        }

        /// The sections that go in front of the companion at the start of a conversation.
        public static let inContext: [Section] = [.background, .interaction, .interests, .preferences, .personality, .endeavors, .circumstances, .companion]
    }

    /// The section a memory belongs in, if any. Memories no longer current are left out.
    public static func section(of f: Fact) -> Section? {
        guard f.category != .sensitive, !MemoryDigest.isPast(f) else { return nil }
        if MemoryRecall.subject(of: f) == .companion { return .companion }
        if f.tagged("interaction") || f.category == .style { return .interaction }
        if f.tagged("project") { return .endeavors }
        if f.metadata?.state == .unresolved || f.tagged("event") || f.category == .updates { return .circumstances }
        if f.tagged("relationship") || f.metadata?.subject == .shared { return .shared }
        if f.tagged("personality") || f.tagged("values") { return .personality }
        if f.tagged("preference") || f.category == .likes || f.category == .dislikes { return .preferences }
        if f.tagged("interest") || f.tagged("idea") { return .interests }
        if f.tagged("background") || f.tagged("people") || f.category == .aboutYou || f.category == .people || f.category == .routines {
            return .background
        }
        return nil
    }

    /// The memories behind each section, newest first.
    public static func inputs(_ store: AboutYouStore) -> [Section: [Fact]] {
        var out: [Section: [Fact]] = [:]
        for f in MemoryDigest.available(store) { if let s = section(of: f) { out[s, default: []].append(f) } }
        return out.mapValues { $0.sorted { $0.updatedAt > $1.updatedAt } }
    }

    /// What a section's memories are now, in one string: any change to any of them changes it.
    static func fingerprint(_ facts: [Fact]) -> String {
        let parts = facts.sorted { $0.id.uuidString < $1.id.uuidString }.map { f in
            [f.id.uuidString, f.text, f.allTags.joined(separator: ","), f.metadata?.evidence?.rawValue ?? "",
             f.metadata?.state?.rawValue ?? ""].joined(separator: "\u{1F}")
        }
        return Insecure.hash(parts.joined(separator: "\u{1E}"))
    }

    public struct Written: Codable, Equatable, Sendable {
        public var text: String
        public var fingerprint: String
        public var sources: [UUID]
        public var writtenAt: Date
    }

    /// The sections as last written, kept on the device (encrypted).
    public struct Cache: Codable, Equatable, Sendable {
        public var sections: [String: Written] = [:]
        public init() {}

        /// The sections that are current: written from exactly the memories there are now.
        public func current(_ store: AboutYouStore) -> [(section: Section, text: String)] {
            let inputs = MemorySummary.inputs(store)
            return Section.allCases.compactMap { s in
                guard let facts = inputs[s], !facts.isEmpty, let w = sections[s.rawValue],
                      w.fingerprint == MemorySummary.fingerprint(facts) else { return nil }
                return (s, w.text)
            }
        }

        /// The sections to write (again): new memories, changed ones, or never written.
        public func stale(_ store: AboutYouStore) -> [Section] {
            let inputs = MemorySummary.inputs(store)
            return Section.allCases.filter { s in
                guard let facts = inputs[s], !facts.isEmpty else { return false }
                return sections[s.rawValue]?.fingerprint != MemorySummary.fingerprint(facts)
            }
        }

        /// When the newest current section was written.
        public func updatedAt(_ store: AboutYouStore) -> Date? {
            let current = Set(current(store).map(\.section.rawValue))
            return sections.filter { current.contains($0.key) }.map(\.value.writtenAt).max()
        }

        /// Sections written from `asked` (the memories as they were when the writer was asked) go
        /// in only where `now` still has exactly those memories; the rest stay stale.
        public mutating func apply(_ written: [Section: String], from asked: AboutYouStore, now: AboutYouStore, at: Date = Date()) {
            let before = MemorySummary.inputs(asked), after = MemorySummary.inputs(now)
            let unchanged = written.filter { s, _ in
                guard let a = before[s], let b = after[s] else { return false }
                return MemorySummary.fingerprint(a) == MemorySummary.fingerprint(b)
            }
            apply(unchanged, store: now, at: at)
        }

        /// Written sections in, sections whose memories are all gone out.
        public mutating func apply(_ written: [Section: String], store: AboutYouStore, at: Date = Date()) {
            let inputs = MemorySummary.inputs(store)
            for (s, text) in written {
                guard let facts = inputs[s], !facts.isEmpty else { continue }
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { continue }
                sections[s.rawValue] = Written(text: t, fingerprint: MemorySummary.fingerprint(facts), sources: facts.map(\.id), writtenAt: at)
            }
            sections = sections.filter { key, _ in Section(rawValue: key).map { !(inputs[$0] ?? []).isEmpty } ?? false }
        }
    }

    // MARK: writing

    public static func instructions(name: String) -> String {
        """
        Produce a concise representation of the accumulated knowledge contained in the supplied memory records, \
        section by section, for the memory of \(name), an AI companion.

        Organize information according to its meaning and conversational relevance. Represent current knowledge \
        while preserving important historical context where necessary. Distinguish established information from \
        provisional understanding: an inferred or reflective record is told as an impression, not as fact. \
        Prioritize what is useful across conversations; leave out passing detail.

        Use only information supported by the supplied memories. Do not introduce new interpretations or information.

        Write each section as a few short, plain sentences without a grammatical subject where natural ("Works \
        as…", "Prefers…", "Enjoys…"), so it reads well both to the person and to \(name). The companion's own \
        section is written the same way, about \(name). Return only the sections asked for.
        """
    }

    public static func schema(_ sections: [Section]) -> JSONValue {
        ["type": "object", "properties": [
            "sections": ["type": "array", "items": ["type": "object", "properties": [
                "section": ["type": "string", "enum": .array(sections.map { .string($0.rawValue) })],
                "text": ["type": "string"],
            ], "required": ["section", "text"], "additionalProperties": false]],
        ], "required": ["sections"], "additionalProperties": false]
    }

    /// The memories for the sections to write, as the writer reads them.
    public static func input(_ store: AboutYouStore, sections: [Section], name: String, maxPerSection: Int = 60) -> String {
        let inputs = inputs(store)
        return sections.compactMap { s -> String? in
            guard let facts = inputs[s], !facts.isEmpty else { return nil }
            let lines = facts.prefix(maxPerSection).map { f -> String in
                var marks: [String] = []
                if let e = f.metadata?.evidence, e == .inferred || e == .reflection { marks.append(e.rawValue) }
                if let st = f.metadata?.state, st != .active { marks.append(st.rawValue) }
                if let d = f.metadata?.occurredAt { marks.append(String(ISO8601DateFormatter().string(from: d).prefix(10))) }
                return "- " + String(f.text.prefix(600)) + (marks.isEmpty ? "" : " (" + marks.joined(separator: ", ") + ")")
            }
            return "Section \"\(s.rawValue)\" (\(s.title(name: name))): \(s.covers).\n" + lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    public static func request(_ store: AboutYouStore, sections: [Section], model: ClaudeModel, name: String) -> ClaudeRequest? {
        let text = input(store, sections: sections, name: name)
        guard !text.isEmpty else { return nil }
        var r = ClaudeRequest(model: model, maxTokens: 3000, effort: "low", system: [SystemBlock(instructions(name: name))],
                              messages: [["role": "user", "content": .string(text)]], jsonSchema: schema(sections))
        // Smith's own housekeeping: a summary the AI declines is never counted against them
        r.countsRefusals = false
        return r
    }

    public static func parse(_ text: String, asked: [Section]) -> [Section: String] {
        guard let v = try? JSONValue.parse(Data(text.utf8)) else { return [:] }
        var out: [Section: String] = [:]
        for item in v["sections"]?.array ?? [] {
            guard let s = item["section"]?.string.flatMap(Section.init(rawValue:)), asked.contains(s),
                  let t = item["text"]?.string else { continue }
            out[s] = t
        }
        return out
    }

    /// The summary for the start of a conversation: the current sections that matter in every one.
    public static func contextText(_ cache: Cache, store: AboutYouStore, user: String?, maxCharacters: Int = 2500) -> String? {
        let current = Dictionary(cache.current(store).map { ($0.section, $0.text) }, uniquingKeysWith: { a, _ in a })
        var remaining = maxCharacters
        var parts: [String] = []
        for s in Section.inContext {
            guard let t = current[s], remaining > 0 else { continue }
            let clipped = String(t.prefix(remaining))
            remaining -= clipped.count
            parts.append(s.contextTitle(user: user) + ": " + clipped)
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }
}

/// A short, stable fingerprint (not for security).
enum Insecure {
    static func hash(_ s: String) -> String {
        // FNV-1a, 64-bit
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return String(h, radix: 16)
    }
}
