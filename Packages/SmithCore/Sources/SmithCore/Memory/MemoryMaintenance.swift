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
    /// How alike two memories must be (`AboutYouStore.likeness`) for a merge to count them as one,
    /// and how alike an update's new wording must stay to its old one (still the same subject).
    static let sameMemoryLikeness = 0.6
    static let sameSubjectLikeness = 0.25
    /// How much a memory merged away must share in words with the one kept (`AboutYouStore.overlap`):
    /// the model judges what is a duplicate; this only stops a merge of memories with little in common.
    static let mergeOverlap = 0.4
    /// How much of the kept memory's wording a merged wording must still carry.
    static let mergedWordingCoverage = 0.6
    /// The longest new wording, the longest insight, and the most insights in one pass.
    static let maximumWording = 2000
    static let maximumInsightLength = 300
    static let maximumInsights = 5
    /// The most operations asked for in one pass, so the answer stays well inside its length.
    static let maximumOperations = 30

    public enum Operation: Equatable, Sendable {
        /// Genuine duplicates: the first id is kept (with `text` when given), the rest removed.
        case merge(keep: UUID, remove: [UUID], text: String?)
        /// No longer current: `historical` (a past circumstance, a resolved matter) or
        /// `superseded` (replaced by `supersededBy`).
        case state([UUID], MemoryMetadata.State, supersededBy: UUID?)
        /// Related but distinct: linked.
        case associate([UUID])
        /// Its wording brought up to what is current now (the old wording kept as a revision).
        case update(UUID, text: String)
        /// A new insight drawn from several memories (linked to them), held as inferred.
        case insight(text: String, sources: [UUID], aboutCompanion: Bool)
        /// Filed under the wrong kind: given this kind's tag in place of the other kinds' (the words stay as they are).
        case file([UUID], tag: String)
    }

    /// The kinds a memory can be refiled under, with what each is for (shown to the model).
    static let filingKinds: [(tag: String, meaning: String)] = [
        ("background", "a lasting fact about who they are and what they do"),
        ("detail", "a small standalone fact: something they own, a song, film or dish they like"),
        ("event", "what they did, felt or were doing on one day"),
        ("preference", "an established like or dislike that shapes their choices"),
        ("interest", "a subject or activity they pursue"),
    ]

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
        update: one memory whose wording is out of date where later memories or recent conversations say what is \
        current now (a project now finished, a plan that happened); give its id and the wording as it is now. Also a \
        memory that claims more than was shown ("has always loved", "never", "everyone", "is obsessed with" from one \
        mention): reword it to what was actually said or shown. Never for something they wrote themselves, never for \
        an event.
        insight: a pattern several memories or conversations show together, worth knowing ("tends to work late on \
        app projects", "comes back to gardening when stressed"); give the ids it rests on (two or more) and one \
        short sentence. Only what they clearly show, never a guess about who they are; at most a few, and none \
        that an existing memory already says.

        file: a memory kept under the wrong kind (the kinds are in its tags). Give its ids and "as", one of: \
        \(filingKinds.map { kind in "\(kind.tag) (\(kind.meaning))" }.joined(separator: "; ")). A passing moment kept as \
        background is an event; a small fact kept as background or as a preference is a detail. Only what is clearly misfiled.

        Never rewrite what happened in an event, and never generalize distinct experiences into one. Give a reason \
        of a few words for each operation. At most \(maximumOperations) operations, the most useful first: \
        duplicates and what is no longer current before links between related memories.
        """
    }

    public static var schema: JSONValue {
        ["type": "object", "properties": [
            "operations": ["type": "array", "items": ["type": "object", "properties": [
                "op": ["type": "string", "enum": ["merge", "historical", "superseded", "associate", "update", "insight", "file"]],
                "as": ["type": "string", "enum": .array(filingKinds.map { kind in .string(kind.tag) })],
                "ids": ["type": "array", "items": ["type": "string"]],
                "by": ["type": "string"],
                "text": ["type": "string"],
                "reason": ["type": "string"],
            ], "required": ["op", "ids", "reason"], "additionalProperties": false]],
        ], "required": ["operations"], "additionalProperties": false]
    }

    /// The memories as the model reads them: short id, text, and what matters for upkeep.
    public static func input(_ store: AboutYouStore) -> String { lines(for: candidates(store)) }

    /// These memories as the model reads them.
    static func lines(for memories: [Fact]) -> String {
        memories.map { memory in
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
    /// `read`: the memories this pass was shown (all of them when none are given).
    public static func validated(_ text: String, store: AboutYouStore, read givenRead: [Fact]? = nil,
                                 allowInsights: Bool = true) -> [Operation] {
        checked(text, store: store, read: givenRead, allowInsights: allowInsights)?.operations ?? []
    }

    /// Whether the answer is the whole JSON asked for (not one cut off and pieced together).
    public static func isWhole(_ text: String) -> Bool { JSONSalvage.whole(text) != nil }

    /// The proposals that pass the checks, and how many were proposed in all; nil when the answer
    /// isn't the JSON asked for (cut off, or something else).
    public static func checked(_ text: String, store: AboutYouStore, read givenRead: [Fact]? = nil,
                               allowInsights: Bool = true) -> (operations: [Operation], proposed: Int)? {
        // The JSON as asked for, or found inside other text (a model that wraps it in a sentence or a code
        // fence), or an answer cut off at its length: every operation that arrived whole is still used
        guard let response = JSONSalvage.whole(text)
            ?? JSONSalvage.objects(in: text, listKey: "operations").map({ operations in ["operations": .array(operations)] as JSONValue })
        else { return nil }
        let read = givenRead ?? candidates(store)
        var insightsKept = 0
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
                // (Shared words only: two wordings of one thing can differ in "not", "rejected")
                if let text, AboutYouStore.coverage(of: keep.text, in: text) < mergedWordingCoverage { continue }
                guard facts.allSatisfy({ fact in
                    fact.id == keep.id || max(AboutYouStore.overlap(fact.text, keep.text), AboutYouStore.overlap(fact.text, text ?? keep.text)) >= mergeOverlap
                }) else { continue }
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
            case "update":
                // One memory, not theirs, not an event, not already past; the new wording still about the same thing
                guard facts.count == 1, let memory = facts.first, !used.contains(memory.id), !theirs(memory), !isEvent(memory),
                      !MemoryDigest.isPast(memory),
                      let wording = item["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !wording.isEmpty, wording != memory.text, wording.count <= maximumWording,
                      AboutYouStore.overlap(memory.text, wording) >= sameSubjectLikeness else { continue }
                operations.append(.update(memory.id, text: wording))
                used.insert(memory.id)
            case "insight":
                // Rests on two or more memories, says something new, a few per pass, and only while it learns on its own
                guard allowInsights, facts.count >= 2, insightsKept < maximumInsights,
                      let wording = item["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !wording.isEmpty, wording.count <= maximumInsightLength,
                      !MemoryDigest.available(store).contains(where: { existing in AboutYouStore.likeness(existing.text, wording) >= sameMemoryLikeness })
                else { continue }
                let aboutCompanion = facts.allSatisfy { fact in MemoryRecall.subject(of: fact) == .companion }
                operations.append(.insight(text: wording, sources: facts.map(\.id), aboutCompanion: aboutCompanion))
                insightsKept += 1
            case "file":
                // A known kind, and only memories not already filed under it; nothing is reworded
                guard let tag = item["as"]?.string, filingKinds.contains(where: { kind in kind.tag == tag }) else { continue }
                let misfiled = facts.filter { memory in !used.contains(memory.id) && !MemoryDigest.isPast(memory) && !memory.tagged(tag) }
                guard !misfiled.isEmpty else { continue }
                operations.append(.file(misfiled.map(\.id), tag: tag))
            default: continue
            }
        }
        return (operations, response["operations"]?.array?.count ?? 0)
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
            case .update(let id, let text):
                guard store.facts.contains(where: { $0.id == id }) else { continue }
                if store.revise(id, text: text, at: date) != nil { done.append("Brought a memory up to date.") }
            case .file(let ids, let tag):
                let otherKinds = Set(filingKinds.map(\.tag)).subtracting([tag])
                for id in ids {
                    guard let memory = store.facts.first(where: { $0.id == id }) else { continue }
                    store.setTags(id, EntryTags.adding(tag, to: memory.allTags.filter { existing in !otherKinds.contains(existing) }), at: date)
                    done.append("Filed a memory under \(tag).")
                }
            case .insight(let text, let sources, let aboutCompanion):
                let stillThere = sources.filter { id in store.facts.contains { $0.id == id } }
                guard stillThere.count >= 2 else { continue }
                var metadata = MemoryMetadata()
                metadata.evidence = .inferred
                metadata.kinds = ["insight"]
                metadata.relatedIDs = stillThere
                store.remember(text, category: aboutCompanion ? .smith : .aboutYou, metadata: metadata, at: date)
                done.append("Wrote a new insight.")
            }
        }
        store.lastMaintained = date
        store.lastMaintenance = done
        return done
    }
}
