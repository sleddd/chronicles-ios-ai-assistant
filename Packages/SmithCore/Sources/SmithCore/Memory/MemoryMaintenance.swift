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
    /// How alike two memories must be (`AboutYouStore.likeness`) for a merge to count them as one.
    static let sameMemoryLikeness = 0.6

    public enum Operation: Equatable, Sendable {
        /// Genuine duplicates: the first id is kept (with `text` when given), the rest removed.
        case merge(keep: UUID, remove: [UUID], text: String?)
        /// No longer current: `historical` (a past circumstance, a resolved matter) or
        /// `superseded` (replaced by `supersededBy`).
        case state([UUID], MemoryMetadata.State, supersededBy: UUID?)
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
        candidates(store).map { memory in
            var parts = ["[\(AboutYouStore.shortID(memory))]", String(memory.text.prefix(500))]
            var meta = ["about: \(MemoryRecall.subject(of: memory).rawValue)"]
            if !memory.allTags.isEmpty { meta.append("tags: " + memory.allTags.joined(separator: ", ")) }
            if let evidence = memory.metadata?.evidence { meta.append("evidence: \(evidence.rawValue)") }
            if let state = memory.metadata?.state { meta.append("state: \(state.rawValue)") }
            if let occurredAt = memory.metadata?.occurredAt { meta.append("occurred: " + Day.key(for: occurredAt)) }
            meta.append("updated: " + Day.key(for: memory.updatedAt))
            if memory.source == .addedByYou || memory.source == .editedByYou { meta.append("written by the person") }
            parts.append("(" + meta.joined(separator: "; ") + ")")
            return parts.joined(separator: " ")
        }.joined(separator: "\n")
    }

    public static func request(_ store: AboutYouStore, model: ClaudeModel, name: String) -> ClaudeRequest? {
        let text = input(store)
        guard !text.isEmpty else { return nil }
        var maintenanceRequest = ClaudeRequest(model: model, maxTokens: 4000, effort: "low", system: [SystemBlock(instructions(name: name))],
                              messages: [["role": "user", "content": .string(text)]], jsonSchema: schema)
        maintenanceRequest.countsRefusals = false
        return maintenanceRequest
    }

    /// The proposals that hold up: every id a memory that was read, and nothing that would lose
    /// something distinct. What doesn't hold up is dropped, never half applied.
    public static func validated(_ text: String, store: AboutYouStore) -> [Operation] {
        guard let response = try? JSONValue.parse(Data(text.utf8)) else { return [] }
        let read = candidates(store)
        let byShort = Dictionary(read.map { (AboutYouStore.shortID($0), $0) }, uniquingKeysWith: { firstFact, _ in firstFact })
        func fact(_ idReference: String) -> Fact? {
            byShort[idReference.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))]
        }
        func isEvent(_ memory: Fact) -> Bool { memory.tagged("event") || memory.metadata?.kinds?.contains("episodic") == true || memory.category == .updates }
        func theirs(_ memory: Fact) -> Bool { memory.source == .addedByYou || memory.source == .editedByYou }
        var used = Set<UUID>()
        var operations: [Operation] = []
        for item in response["operations"]?.array ?? [] {
            let idReferences = item["ids"]?.array?.compactMap(\.string) ?? []
            let facts = idReferences.compactMap(fact)
            // Every id must be one that was read, each once; nothing touched twice in one pass
            guard facts.count == idReferences.count, Set(facts.map(\.id)).count == facts.count, !facts.isEmpty else { continue }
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
                // A merge says the same: the others must be near enough what the kept one says,
                // and new wording must still say what the kept one said (never a different memory)
                if let text, AboutYouStore.likeness(keep.text, text) < sameMemoryLikeness { continue }
                guard facts.allSatisfy({ fact in fact.id == keep.id || AboutYouStore.likeness(fact.text, text ?? keep.text) >= sameMemoryLikeness }) else { continue }
                operations.append(.merge(keep: keep.id, remove: facts.map(\.id).filter { $0 != keep.id }, text: text))
                used.formUnion(facts.map(\.id))
            case "historical":
                let open = facts.filter { !MemoryDigest.isPast($0) && !used.contains($0.id) }
                guard !open.isEmpty else { continue }
                operations.append(.state(open.map(\.id), .historical, supersededBy: nil))
                used.formUnion(open.map(\.id))
            case "superseded":
                // The newer one must still be there: not merged away or marked earlier in this pass
                guard let newer = item["by"]?.string.flatMap(fact), !MemoryDigest.isPast(newer), !used.contains(newer.id) else { continue }
                let old = facts.filter { $0.id != newer.id && !MemoryDigest.isPast($0) && !used.contains($0.id) && $0.updatedAt <= newer.updatedAt
                    && MemoryRecall.subject(of: $0) == MemoryRecall.subject(of: newer) }
                guard !old.isEmpty else { continue }
                operations.append(.state(old.map(\.id), .superseded, supersededBy: newer.id))
                used.formUnion(old.map(\.id))
            case "associate":
                guard facts.count >= 2 else { continue }
                operations.append(.associate(facts.map(\.id)))
            default: continue
            }
        }
        return operations
    }

    /// Applies checked operations. Returns a line for each change made.
    @discardableResult
    public static func apply(_ operations: [Operation], to store: inout AboutYouStore, at date: Date = Date()) -> [String] {
        var done: [String] = []
        for operation in operations {
            switch operation {
            case .merge(let keep, let remove, let text):
                guard store.facts.contains(where: { $0.id == keep }) else { continue }
                let gone = remove.compactMap { id in store.facts.first { $0.id == id } }
                guard !gone.isEmpty else { continue }
                if let text { store.revise(keep, text: text, at: date) }
                // The kept one carries what the others had: their tags and links, and the strongest evidence
                if let keptIndex = store.facts.firstIndex(where: { $0.id == keep }) {
                    var tags = store.facts[keptIndex].allTags
                    for goneFact in gone { for tag in goneFact.allTags { tags = EntryTags.adding(tag, to: tags) } }
                    store.facts[keptIndex].tags = tags
                    var keptMetadata = store.facts[keptIndex].metadata ?? MemoryMetadata()
                    let links = Set(gone.flatMap { $0.metadata?.relatedIDs ?? [] }).subtracting(remove + [keep])
                    keptMetadata.relatedIDs = Array(Set(keptMetadata.relatedIDs ?? []).union(links))
                    if keptMetadata.relatedIDs?.isEmpty == true { keptMetadata.relatedIDs = nil }
                    if gone.contains(where: { $0.metadata?.evidence == .explicit || $0.source == .saidInChat }) { keptMetadata.evidence = .explicit }
                    keptMetadata.mergedIDs = (keptMetadata.mergedIDs ?? []) + gone.map(\.id) + gone.flatMap { $0.metadata?.mergedIDs ?? [] }
                    store.facts[keptIndex].metadata = keptMetadata
                    store.facts[keptIndex].updatedAt = date
                }
                // What pointed at a removed one points at the kept one: deleting it must not take
                // the reflections and inferences built on it along (see `AboutYouStore.delete`)
                let removed = Set(gone.map(\.id))
                for factIndex in store.facts.indices where !removed.contains(store.facts[factIndex].id) {
                    guard var metadata = store.facts[factIndex].metadata else { continue }
                    var changed = false
                    if let relatedIDs = metadata.relatedIDs, !removed.isDisjoint(with: relatedIDs) {
                        var next: [UUID] = []
                        for id in relatedIDs { let redirectedID = removed.contains(id) ? keep : id; if redirectedID != store.facts[factIndex].id && !next.contains(redirectedID) { next.append(redirectedID) } }
                        metadata.relatedIDs = next.isEmpty ? nil : next; changed = true
                    }
                    if let supersededID = metadata.supersedesID, removed.contains(supersededID) { metadata.supersedesID = keep; changed = true }
                    if changed { store.facts[factIndex].metadata = metadata; store.facts[factIndex].updatedAt = date }
                }
                for goneFact in gone { store.delete(goneFact.id, at: date) }
                done.append("Merged \(gone.count + 1) memories into one.")
            case .state(let ids, let state, let newerID):
                var markedCount = 0
                for id in ids {
                    if state == .superseded, let newerID {
                        if store.supersede(id, by: newerID, at: date) { markedCount += 1 }
                        continue
                    }
                    guard let factIndex = store.facts.firstIndex(where: { $0.id == id }) else { continue }
                    var metadata = store.facts[factIndex].metadata ?? MemoryMetadata()
                    metadata.state = state
                    store.facts[factIndex].metadata = metadata
                    store.facts[factIndex].updatedAt = date
                    markedCount += 1
                }
                if markedCount > 0 { done.append("Marked \(markedCount) \(markedCount == 1 ? "memory" : "memories") \(state.rawValue).") }
            case .associate(let ids):
                if store.associate(ids, at: date) > 0 { done.append("Linked \(ids.count) related memories.") }
            }
        }
        store.lastMaintained = date
        store.lastMaintenance = done
        return done
    }
}
