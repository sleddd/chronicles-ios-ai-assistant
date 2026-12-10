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
    public static func section(of memory: Fact) -> Section? {
        guard memory.category != .sensitive, !MemoryDigest.isPast(memory) else { return nil }
        if MemoryRecall.subject(of: memory) == .companion { return .companion }
        if memory.tagged("interaction") || memory.category == .style { return .interaction }
        if memory.tagged("project") { return .endeavors }
        if memory.metadata?.state == .unresolved || memory.tagged("event") || memory.category == .updates { return .circumstances }
        if memory.tagged("relationship") || memory.metadata?.subject == .shared { return .shared }
        if memory.tagged("personality") || memory.tagged("values") { return .personality }
        if memory.tagged("preference") || memory.category == .likes || memory.category == .dislikes { return .preferences }
        if memory.tagged("interest") || memory.tagged("idea") { return .interests }
        if memory.tagged("background") || memory.tagged("people") || memory.category == .aboutYou || memory.category == .people || memory.category == .routines {
            return .background
        }
        return nil
    }

    /// The memories behind each section, newest first.
    public static func inputs(_ store: AboutYouStore) -> [Section: [Fact]] {
        var bySection: [Section: [Fact]] = [:]
        for memory in MemoryDigest.available(store) { if let memorySection = section(of: memory) { bySection[memorySection, default: []].append(memory) } }
        return bySection.mapValues { $0.sorted { $0.updatedAt > $1.updatedAt } }
    }

    /// What a section's memories are now, in one string: any change to any of them changes it.
    static func fingerprint(_ facts: [Fact]) -> String {
        let parts = facts.sorted { $0.id.uuidString < $1.id.uuidString }.map { memory in
            [memory.id.uuidString, memory.text, memory.allTags.joined(separator: ","), memory.metadata?.evidence?.rawValue ?? "",
             memory.metadata?.state?.rawValue ?? ""].joined(separator: "\u{1F}")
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
            return Section.allCases.compactMap { section in
                guard let facts = inputs[section], !facts.isEmpty, let written = sections[section.rawValue],
                      written.fingerprint == MemorySummary.fingerprint(facts) else { return nil }
                return (section, written.text)
            }
        }

        /// The sections to write (again): new memories, changed ones, or never written.
        public func stale(_ store: AboutYouStore) -> [Section] {
            let inputs = MemorySummary.inputs(store)
            return Section.allCases.filter { section in
                guard let facts = inputs[section], !facts.isEmpty else { return false }
                return sections[section.rawValue]?.fingerprint != MemorySummary.fingerprint(facts)
            }
        }

        /// When the newest current section was written.
        public func updatedAt(_ store: AboutYouStore) -> Date? {
            let current = Set(current(store).map(\.section.rawValue))
            return sections.filter { current.contains($0.key) }.map(\.value.writtenAt).max()
        }

        /// Sections written from `asked` (the memories as they were when the writer was asked) go
        /// in only where `now` still has exactly those memories; the rest stay stale.
        public mutating func apply(_ written: [Section: String], from asked: AboutYouStore, now: AboutYouStore, at date: Date = Date()) {
            let before = MemorySummary.inputs(asked), after = MemorySummary.inputs(now)
            let unchanged = written.filter { section, _ in
                guard let factsBefore = before[section], let factsAfter = after[section] else { return false }
                return MemorySummary.fingerprint(factsBefore) == MemorySummary.fingerprint(factsAfter)
            }
            apply(unchanged, store: now, at: date)
        }

        /// Written sections in, sections whose memories are all gone out.
        public mutating func apply(_ written: [Section: String], store: AboutYouStore, at date: Date = Date()) {
            let inputs = MemorySummary.inputs(store)
            for (section, text) in written {
                guard let facts = inputs[section], !facts.isEmpty else { continue }
                let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedText.isEmpty else { continue }
                sections[section.rawValue] = Written(text: trimmedText, fingerprint: MemorySummary.fingerprint(facts), sources: facts.map(\.id), writtenAt: date)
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
        return sections.compactMap { section -> String? in
            guard let facts = inputs[section], !facts.isEmpty else { return nil }
            let lines = facts.prefix(maxPerSection).map { memory -> String in
                var marks: [String] = []
                if let evidence = memory.metadata?.evidence, evidence == .inferred || evidence == .reflection { marks.append(evidence.rawValue) }
                if let state = memory.metadata?.state, state != .active { marks.append(state.rawValue) }
                if let occurredAt = memory.metadata?.occurredAt { marks.append(String(ISO8601DateFormatter().string(from: occurredAt).prefix(10))) }
                return "- " + String(memory.text.prefix(600)) + (marks.isEmpty ? "" : " (" + marks.joined(separator: ", ") + ")")
            }
            return "Section \"\(section.rawValue)\" (\(section.title(name: name))): \(section.covers).\n" + lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    public static func request(_ store: AboutYouStore, sections: [Section], model: ClaudeModel, name: String) -> ClaudeRequest? {
        let text = input(store, sections: sections, name: name)
        guard !text.isEmpty else { return nil }
        var summaryRequest = ClaudeRequest(model: model, maxTokens: 3000, effort: "low", system: [SystemBlock(instructions(name: name))],
                              messages: [["role": "user", "content": .string(text)]], jsonSchema: schema(sections))
        // Smith's own housekeeping: a summary the AI declines is never counted against them
        summaryRequest.countsRefusals = false
        return summaryRequest
    }

    public static func parse(_ text: String, asked: [Section]) -> [Section: String] {
        guard let response = try? JSONValue.parse(Data(text.utf8)) else { return [:] }
        var parsed: [Section: String] = [:]
        for item in response["sections"]?.array ?? [] {
            guard let section = item["section"]?.string.flatMap(Section.init(rawValue:)), asked.contains(section),
                  let sectionText = item["text"]?.string else { continue }
            parsed[section] = sectionText
        }
        return parsed
    }

    /// The summary for the start of a conversation: the current sections that matter in every one.
    public static func contextText(_ cache: Cache, store: AboutYouStore, user: String?, maxCharacters: Int = 2500) -> String? {
        let current = Dictionary(cache.current(store).map { ($0.section, $0.text) }, uniquingKeysWith: { firstText, _ in firstText })
        var remaining = maxCharacters
        var parts: [String] = []
        for section in Section.inContext {
            guard let sectionText = current[section], remaining > 0 else { continue }
            let clipped = String(sectionText.prefix(remaining))
            remaining -= clipped.count
            parts.append(section.contextTitle(user: user) + ": " + clipped)
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }
}

/// A short, stable fingerprint (not for security).
enum Insecure {
    static func hash(_ text: String) -> String {
        // FNV-1a, 64-bit
        var fnvHash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 { fnvHash ^= UInt64(byte); fnvHash = fnvHash &* 0x100000001b3 }
        return String(fnvHash, radix: 16)
    }
}
