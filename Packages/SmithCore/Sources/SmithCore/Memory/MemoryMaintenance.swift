import Foundation

/// Periodic upkeep of AI Memory: a model reads the memories and proposes changes (genuine
/// duplicates merged, what is no longer current marked historical or superseded, related
/// memories linked). The proposals are checked here before anything changes, and nothing
/// distinct is merged away: events stay separate, what they said or wrote stays in their
/// words, and historical knowledge is marked, never deleted.
public enum MemoryMaintenance {
    /// Not more often than this, and only when memory changed since the last time.
    public static let interval: TimeInterval = 7 * 86_400
    /// The most memories read in one pass (newest first).
    public static let maxMemories = 300

    public enum Operation: Equatable, Sendable {
        /// Genuine duplicates: the first id is kept (with `text` when given), the rest removed.
        case merge(keep: UUID, remove: [UUID], text: String?)
        /// No longer current: `historical` (a past circumstance, a resolved matter) or
        /// `superseded` (replaced by `by`).
        case state([UUID], MemoryMetadata.State, by: UUID?)
        /// Related but distinct: linked.
        case associate([UUID])
    }

    /// Whether a pass is due: memory changed since the last one, and it was long enough ago.
    public static func due(_ store: AboutYouStore, now: Date = Date()) -> Bool {
        let available = MemoryDigest.available(store)
        guard available.count >= 2 else { return false }
        guard let last = store.lastMaintained else { return true }
        let changed = available.contains { $0.updatedAt > last }
        return changed && now.timeIntervalSince(last) >= interval
    }

    static func candidates(_ store: AboutYouStore) -> [Fact] {
        Array(MemoryDigest.available(store).sorted { $0.updatedAt > $1.updatedAt }.prefix(maxMemories))
    }

    public static func instructions(name: String) -> String {
        """
        You maintain the persistent memory of \(name), an AI companion: memories about the person, about \(name), \
        about experiences they share and about other subjects. Review the supplied memories and propose only the \
        maintenance they genuinely need. Proposing nothing is often right.

        merge: memories expressing substantially the same knowledge. Similar memories are not necessarily \
        duplicates: an interest and a specific question within it are distinct; separate events are distinct even \
        when alike. Give the ids, the one to keep first, and the merged wording only when the kept one should say \
        more; never merge an event with anything else.
        state "historical": a past circumstance or a matter now resolved, kept as history. state "superseded": \
        knowledge replaced by a newer memory; give that memory's id as "by". A later explicit statement outweighs an \
        earlier inference; statements about different circumstances are not contradictions. Where it is uncertain, \
        change nothing.
        associate: related but distinct memories worth connecting (an interest and an idea, an experience and a \
        later reflection, a project and a discovery).

        Never rewrite what happened in an event, and never generalize distinct experiences into one. Give a short \
        reason for each operation.
        """
    }

    public static var schema: JSONValue {
        ["type": "object", "properties": [
            "operations": ["type": "array", "items": ["type": "object", "properties": [
                "op": ["type": "string", "enum": ["merge", "historical", "superseded", "associate"]],
                "ids": ["type": "array", "items": ["type": "string"]],
                "by": ["type": "string"],
                "text": ["type": "string"],
                "reason": ["type": "string"],
            ], "required": ["op", "ids", "reason"], "additionalProperties": false]],
        ], "required": ["operations"], "additionalProperties": false]
    }

    /// The memories as the model reads them: short id, text, and what matters for upkeep.
    public static func input(_ store: AboutYouStore) -> String {
        let iso = ISO8601DateFormatter()
        return candidates(store).map { f in
            var parts = ["[\(AboutYouStore.shortID(f))]", String(f.text.prefix(500))]
            var meta = ["about: \(MemoryRecall.subject(of: f).rawValue)"]
            if !f.allTags.isEmpty { meta.append("tags: " + f.allTags.joined(separator: ", ")) }
            if let e = f.metadata?.evidence { meta.append("evidence: \(e.rawValue)") }
            if let s = f.metadata?.state { meta.append("state: \(s.rawValue)") }
            if let d = f.metadata?.occurredAt { meta.append("occurred: " + String(iso.string(from: d).prefix(10))) }
            meta.append("updated: " + String(iso.string(from: f.updatedAt).prefix(10)))
            if f.source == .addedByYou || f.source == .editedByYou { meta.append("written by the person") }
            parts.append("(" + meta.joined(separator: "; ") + ")")
            return parts.joined(separator: " ")
        }.joined(separator: "\n")
    }

    public static func request(_ store: AboutYouStore, model: ClaudeModel, name: String) -> ClaudeRequest? {
        let text = input(store)
        guard !text.isEmpty else { return nil }
        var r = ClaudeRequest(model: model, maxTokens: 4000, effort: "low", system: [SystemBlock(instructions(name: name))],
                              messages: [["role": "user", "content": .string(text)]], jsonSchema: schema)
        r.countsRefusals = false
        return r
    }

    /// The proposals that hold up: every id a memory that was read, and nothing that would lose
    /// something distinct. What doesn't hold up is dropped, never half applied.
    public static func validated(_ text: String, store: AboutYouStore) -> [Operation] {
        guard let v = try? JSONValue.parse(Data(text.utf8)) else { return [] }
        let read = candidates(store)
        let byShort = Dictionary(read.map { (AboutYouStore.shortID($0), $0) }, uniquingKeysWith: { a, _ in a })
        func fact(_ ref: String) -> Fact? {
            byShort[ref.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))]
        }
        func isEvent(_ f: Fact) -> Bool { f.tagged("event") || f.metadata?.kinds?.contains("episodic") == true || f.category == .updates }
        func theirs(_ f: Fact) -> Bool { f.source == .addedByYou || f.source == .editedByYou }
        var used = Set<UUID>()
        var out: [Operation] = []
        for item in v["operations"]?.array ?? [] {
            let refs = item["ids"]?.array?.compactMap(\.string) ?? []
            let facts = refs.compactMap(fact)
            // Every id must be one that was read, each once; nothing touched twice in one pass
            guard facts.count == refs.count, Set(facts.map(\.id)).count == facts.count, !facts.isEmpty else { continue }
            switch item["op"]?.string {
            case "merge":
                guard facts.count >= 2, used.isDisjoint(with: facts.map(\.id)) else { continue }
                // Only about the same one, never an event, never two of their own
                guard Set(facts.map { MemoryRecall.subject(of: $0) }).count == 1, !facts.contains(where: isEvent),
                      facts.filter(theirs).count <= 1 else { continue }
                // Something they wrote is the one kept, in their words
                let keep = facts.first(where: theirs) ?? facts[0]
                let merged = item["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
                let text = theirs(keep) ? nil : merged.flatMap { $0.isEmpty || $0 == keep.text ? nil : String($0.prefix(2000)) }
                // A merge says the same: the others must be near enough what the kept one says
                guard facts.allSatisfy({ $0.id == keep.id || AboutYouStore.likeness($0.text, text ?? keep.text) >= 0.6 }) else { continue }
                out.append(.merge(keep: keep.id, remove: facts.map(\.id).filter { $0 != keep.id }, text: text))
                used.formUnion(facts.map(\.id))
            case "historical":
                let open = facts.filter { !MemoryDigest.isPast($0) && !used.contains($0.id) }
                guard !open.isEmpty else { continue }
                out.append(.state(open.map(\.id), .historical, by: nil))
                used.formUnion(open.map(\.id))
            case "superseded":
                guard let by = item["by"]?.string.flatMap(fact), !MemoryDigest.isPast(by) else { continue }
                let old = facts.filter { $0.id != by.id && !MemoryDigest.isPast($0) && !used.contains($0.id) && $0.updatedAt <= by.updatedAt
                    && MemoryRecall.subject(of: $0) == MemoryRecall.subject(of: by) }
                guard !old.isEmpty else { continue }
                out.append(.state(old.map(\.id), .superseded, by: by.id))
                used.formUnion(old.map(\.id))
            case "associate":
                guard facts.count >= 2 else { continue }
                out.append(.associate(facts.map(\.id)))
            default: continue
            }
        }
        return out
    }

    /// Applies checked operations. Returns a line for each change made.
    @discardableResult
    public static func apply(_ ops: [Operation], to store: inout AboutYouStore, at: Date = Date()) -> [String] {
        var done: [String] = []
        for op in ops {
            switch op {
            case .merge(let keep, let remove, let text):
                guard store.facts.contains(where: { $0.id == keep }) else { continue }
                let gone = remove.compactMap { id in store.facts.first { $0.id == id } }
                guard !gone.isEmpty else { continue }
                if let text { store.revise(keep, text: text, at: at) }
                // The kept one carries what the others had: their tags and links, and the strongest evidence
                if let i = store.facts.firstIndex(where: { $0.id == keep }) {
                    var tags = store.facts[i].allTags
                    for g in gone { for t in g.allTags { tags = EntryTags.adding(t, to: tags) } }
                    store.facts[i].tags = tags
                    var m = store.facts[i].metadata ?? MemoryMetadata()
                    let links = Set(gone.flatMap { $0.metadata?.relatedIDs ?? [] }).subtracting(remove + [keep])
                    m.relatedIDs = Array(Set(m.relatedIDs ?? []).union(links))
                    if m.relatedIDs?.isEmpty == true { m.relatedIDs = nil }
                    if gone.contains(where: { $0.metadata?.evidence == .explicit || $0.source == .saidInChat }) { m.evidence = .explicit }
                    m.mergedIDs = (m.mergedIDs ?? []) + gone.map(\.id) + gone.flatMap { $0.metadata?.mergedIDs ?? [] }
                    store.facts[i].metadata = m
                    store.facts[i].updatedAt = at
                }
                // What pointed at a removed one points at the kept one: deleting it must not take
                // the reflections and inferences built on it along (see `AboutYouStore.delete`)
                let removed = Set(gone.map(\.id))
                for i in store.facts.indices where !removed.contains(store.facts[i].id) {
                    guard var m = store.facts[i].metadata else { continue }
                    var changed = false
                    if let r = m.relatedIDs, !removed.isDisjoint(with: r) {
                        var next: [UUID] = []
                        for id in r { let t = removed.contains(id) ? keep : id; if t != store.facts[i].id && !next.contains(t) { next.append(t) } }
                        m.relatedIDs = next.isEmpty ? nil : next; changed = true
                    }
                    if let s = m.supersedesID, removed.contains(s) { m.supersedesID = keep; changed = true }
                    if changed { store.facts[i].metadata = m; store.facts[i].updatedAt = at }
                }
                for g in gone { store.delete(g.id, at: at) }
                done.append("Merged \(gone.count + 1) memories into one.")
            case .state(let ids, let state, let by):
                var n = 0
                for id in ids {
                    if state == .superseded, let by { store.supersede(id, by: by, at: at); n += 1; continue }
                    guard let i = store.facts.firstIndex(where: { $0.id == id }) else { continue }
                    var m = store.facts[i].metadata ?? MemoryMetadata()
                    m.state = state
                    store.facts[i].metadata = m
                    store.facts[i].updatedAt = at
                    n += 1
                }
                if n > 0 { done.append("Marked \(n) \(n == 1 ? "memory" : "memories") \(state.rawValue).") }
            case .associate(let ids):
                if store.associate(ids, at: at) > 0 { done.append("Linked \(ids.count) related memories.") }
            }
        }
        store.lastMaintained = at
        store.lastMaintenance = done
        return done
    }
}
