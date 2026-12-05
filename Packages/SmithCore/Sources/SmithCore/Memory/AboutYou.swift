import Foundation

/// What Smith learns about the person (plan, section 11). Separate from
/// Chronicles data; never written back; editable and deletable by the person.
public struct Fact: Codable, Equatable, Sendable, Identifiable {
    public enum Category: String, Codable, CaseIterable, Sendable {
        /// `smith`: about Smith himself (his likes, dislikes, interests, what matters to him).
        case aboutYou, people, likes, dislikes, routines, style, updates, sensitive, smith
        public var label: String {
            switch self {
            case .aboutYou: "About you"; case .people: "People"; case .likes: "Likes"; case .dislikes: "Dislikes"
            case .routines: "Routines"; case .style: "How you like Smith to be"; case .updates: "Life updates"
            case .sensitive: "Private"; case .smith: "Smith's own"
            }
        }
    }
    public enum Source: String, Codable, Sendable { case saidInChat, noticed, addedByYou, editedByYou }

    public var id: UUID
    public var text: String
    public var category: Category
    public var source: Source
    public var confirmed: Bool
    public var createdAt: Date
    public var updatedAt: Date
    /// When it last came up (saved, or noted again).
    public var lastSeen: Date
    /// The section Smith keeps it in: a name he chooses. nil: the kind's own name (older notes).
    public var section: String? = nil

    /// Whom it is about: Smith himself, or them.
    public var aboutSmith: Bool { category == .smith }
    /// The section it shows under.
    public var sectionName: String { section.flatMap { $0.isEmpty ? nil : $0 } ?? category.label }

    public init(id: UUID = UUID(), text: String, category: Category, source: Source, confirmed: Bool, at: Date = Date()) {
        self.id = id; self.text = text; self.category = category; self.source = source; self.confirmed = confirmed
        self.createdAt = at; self.updatedAt = at; self.lastSeen = at
    }

    public var sourceLabel: String {
        switch source {
        case .saidInChat: "Said in chat"; case .noticed: "Smith noticed"
        case .addedByYou: "Added by you"; case .editedByYou: "Edited by you"
        }
    }
}

/// An old "won't learn again" marker. No longer made or kept: read only so the ones already
/// in Chronicles are recognized, and deleted there at the next sync.
public struct DontLearn: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var marker: String
    public var createdAt: Date
    public init(id: UUID = UUID(), marker: String, at: Date = Date()) { self.id = id; self.marker = marker; self.createdAt = at }
}

/// Deleted records are kept as small markers so a delete syncs and doesn't come back.
public struct Tombstone: Codable, Equatable, Sendable, Hashable {
    public var id: UUID
    public var deletedAt: Date
    public init(id: UUID, deletedAt: Date) { self.id = id; self.deletedAt = deletedAt }
}

public struct AboutYouStore: Codable, Equatable, Sendable {
    public var facts: [Fact] = []
    public var tombstones: [Tombstone] = []
    public var paused = false
    public var shareWithHenry = false
    public init() {}

    public static let maxInContext = 40

    // MARK: changes the person makes

    @discardableResult
    public mutating func remember(_ text: String, category: Fact.Category, section: String? = nil, at: Date = Date()) -> Fact {
        var f = Fact(text: text, category: category, source: .saidInChat, confirmed: true, at: at)
        f.section = section
        facts.append(f)
        return f
    }

    public mutating func add(_ text: String, category: Fact.Category, at: Date = Date()) {
        facts.append(Fact(text: text, category: category, source: .addedByYou, confirmed: true, at: at))
    }

    /// An edit makes the fact confirmed and the person's wording the truth.
    public mutating func edit(_ id: UUID, text: String, category: Fact.Category? = nil, at: Date = Date()) {
        guard let i = facts.firstIndex(where: { $0.id == id }) else { return }
        facts[i].text = text
        if let category { facts[i].category = category }
        facts[i].source = .editedByYou
        facts[i].confirmed = true
        facts[i].updatedAt = at
    }

    /// Deletes a fact (on every device). Returns it for Undo.
    @discardableResult
    public mutating func delete(_ id: UUID, at: Date = Date()) -> Fact? {
        guard let i = facts.firstIndex(where: { $0.id == id }) else { return nil }
        tombstones.append(Tombstone(id: id, deletedAt: at))
        return facts.remove(at: i)
    }

    public mutating func undoDelete(_ fact: Fact, at: Date = Date()) {
        tombstones.removeAll { $0.id == fact.id }
        var f = fact; f.updatedAt = at
        facts.append(f)
    }

    public mutating func clearAll(at: Date = Date()) {
        tombstones += facts.map { Tombstone(id: $0.id, deletedAt: at) }
        facts = []
    }

    // MARK: learning

    /// Something Smith noticed in conversation and saved on his own (how an
    /// appointment went, news, a plan, a person, a like). Kept: nothing for them to
    /// approve (they can edit or remove it, on the Me page or in Chronicles).
    /// Returns nil when learning is paused or it's already known.
    public mutating func note(_ text: String, category: Fact.Category, section: String? = nil, day: String? = nil, at: Date = Date()) -> Fact? {
        guard !paused else { return nil }
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        // A life update carries its date, so "today" still makes sense next month
        if category == .updates, let day, !t.hasPrefix(Day.short(day)) { t = "\(Day.short(day)): \(t)" }
        var candidate = Fact(text: t, category: category, source: .noticed, confirmed: true, at: at)
        candidate.section = section
        if let i = facts.firstIndex(where: { $0.text.caseInsensitiveCompare(t) == .orderedSame }) {
            facts[i].lastSeen = at
            return nil
        }
        facts.append(candidate)
        return candidate
    }

    /// Adds facts suggested at the end of a conversation (kept, like the rest), unless
    /// learning is paused, the fact is sensitive (only an explicit "remember"
    /// saves those), or it's already known.
    public mutating func suggest(_ suggestions: [(text: String, category: Fact.Category)], at: Date = Date()) -> [Fact] {
        guard !paused else { return [] }
        var added: [Fact] = []
        for s in suggestions.prefix(3) {
            guard s.category != .sensitive else { continue }
            let candidate = Fact(text: s.text, category: s.category, source: .noticed, confirmed: true, at: at)
            if let i = facts.firstIndex(where: { $0.text.caseInsensitiveCompare(s.text) == .orderedSame }) {
                facts[i].lastSeen = at
                continue
            }
            facts.append(candidate)
            added.append(candidate)
        }
        return added
    }

    /// Notes from before every note was kept: kept now (none waits for approval or fades).
    public mutating func keepAll() {
        guard facts.contains(where: { !$0.confirmed }) else { return }
        for i in facts.indices { facts[i].confirmed = true }
    }

    /// Smith moving a note: to another section, and/or to being about himself or about them.
    public mutating func move(_ id: UUID, section: String?, aboutSmith: Bool?, at: Date = Date()) {
        guard let i = facts.firstIndex(where: { $0.id == id }) else { return }
        if let section { facts[i].section = section }
        if let aboutSmith, aboutSmith != facts[i].aboutSmith { facts[i].category = aboutSmith ? .smith : .aboutYou }
        facts[i].updatedAt = at
    }

    /// Smith renaming one of his sections, on every note in it. Returns how many moved.
    @discardableResult
    public mutating func renameSection(_ old: String, to new: String, at: Date = Date()) -> Int {
        var n = 0
        for i in facts.indices where facts[i].sectionName.caseInsensitiveCompare(old) == .orderedSame {
            facts[i].section = new; facts[i].updatedAt = at; n += 1
        }
        return n
    }

    /// Saved notes that already say much the same as `text`: most of their meaningful words
    /// in common, or one holding the other.
    public func similar(to text: String) -> [Fact] {
        let mine = Self.words(text)
        guard !mine.isEmpty else { return [] }
        let plain = Self.plain(text)
        return facts.filter { f in
            let theirs = Self.words(f.text)
            guard !theirs.isEmpty else { return false }
            let p = Self.plain(f.text)
            if p.contains(plain) || plain.contains(p) { return true }
            let shared = Double(mine.intersection(theirs).count)
            return shared / Double(min(mine.count, theirs.count)) >= 0.7 && shared >= 2
        }
    }

    static func plain(_ s: String) -> String {
        s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }
    static let little: Set<String> = ["the", "and", "that", "with", "they", "them", "their", "have", "has", "for", "this",
                                      "from", "about", "when", "what", "likes", "like", "really", "very", "just", "been", "into"]
    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            .filter { $0.count > 2 && !little.contains($0) })
    }

    /// A short id for a note, as recall shows it: the first 8 characters of its UUID.
    public static func shortID(_ f: Fact) -> String { String(f.id.uuidString.lowercased().prefix(8)) }

    /// The note an id from recall names, or else the one sharing the most words with `ref`.
    public func find(_ ref: String) -> Fact? {
        let r = ref.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]#"))
        if r.count >= 6, let f = facts.first(where: { $0.id.uuidString.lowercased().hasPrefix(r) }) { return f }
        let needle = Set(r.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 2 })
        func overlap(_ f: Fact) -> Int {
            needle.intersection(f.text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)).count
        }
        guard let best = facts.max(by: { overlap($0) < overlap($1) }), overlap(best) > 0 else { return nil }
        return best
    }

    /// Smith changing one of his notes (something changed, or he had it wrong). Returns the old text.
    @discardableResult
    public mutating func revise(_ id: UUID, text: String, at: Date = Date()) -> String? {
        guard let i = facts.firstIndex(where: { $0.id == id }) else { return nil }
        let old = facts[i].text
        facts[i].text = text; facts[i].updatedAt = at; facts[i].lastSeen = at
        return old
    }

    /// The "About you" block for Smith's context.
    /// `excluding`: facts to leave out this time (a letter leaves out what earlier letters already said).
    public func contextText(excluding: Set<UUID> = []) -> String? {
        // Confirmed first, and within each the most recent: past the limit it is the
        // oldest that drop out, never what they just asked Smith to remember
        let use = facts.filter { !excluding.contains($0.id) }.sorted { a, b in
            a.confirmed != b.confirmed ? a.confirmed : a.updatedAt > b.updatedAt
        }.prefix(Self.maxInContext)
        guard !use.isEmpty else { return nil }
        var lines = ["What you know about them (use it naturally; don't recite it back):"]
        for c in Fact.Category.allCases {
            let items = use.filter { $0.category == c }
            guard !items.isEmpty else { continue }
            lines.append("\(c.label):")
            lines += items.map { "- \($0.text)" }
        }
        return lines.joined(separator: "\n")
    }
}

/// A conversation, kept as a summary only (plan, section 2).
public struct ConversationSummary: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var day: String
    public var text: String
    public var updatedAt: Date
    public init(id: UUID = UUID(), day: String, text: String, at: Date = Date()) {
        self.id = id; self.day = day; self.text = text; self.updatedAt = at
    }
}
