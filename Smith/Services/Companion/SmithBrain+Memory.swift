import Foundation
import SmithCore

// The memory tool's handler: what Smith saves, changes, links and removes in AI Memory.
extension SmithBrain {
    /// What the memory tool's search reads, taken on the main thread so the search itself can run
    /// off it. Nil with memory off (the tool then answers as `memory(_:)` does).
    func searchableMemories() -> (aboutYou: AboutYouStore, conversations: [ConversationSummary])? {
        guard store.settings.memoryEnabled else { return nil }
        return (store.aboutYou, store.conversations)
    }

    /// The memory tool: saves at once and shows "Smith will remember: …" with Edit / Undo.
    func memory(_ action: MemoryTool.Action) -> String {
        let clearing: Bool = { if case .remove = action { true } else { false } }()
        guard store.settings.memoryEnabled || clearing else {
            return "Memory is off in Settings, so nothing was saved."
        }
        /// The memory a reference names. Anything that changes or removes a memory names it by its
        /// id only (`allowWordMatch` false): a guess from shared words must never pick what is changed.
        func named(_ reference: String, allowWordMatch: Bool = true) -> Fact? {
            guard let fact = store.aboutYou.find(reference, allowWordMatch: allowWordMatch), fact.category != .sensitive else { return nil }
            return fact
        }
        func tag(_ fact: Fact) -> String { "[\(AboutYouStore.shortID(fact))]" }
        func describe(_ fact: Fact) -> String {
            "\(tag(fact)) \"\(fact.text)\"" + (fact.allTags.isEmpty ? "" : " (" + fact.allTags.joined(separator: ", ") + ")")
        }
        /// Saved memories that already say much the same, said instead of saving a second copy.
        func already(_ save: MemoryTool.Save, companion: Bool) -> String? {
            // An event or a reflection is its own record even when it shares words with another
            let distinct = save.tags.contains { tag in EntryTags.same(tag, "event") || EntryTags.same(tag, "reflection") }
                || save.metadata.evidence == .reflection || save.supersedes != nil
            let candidates = distinct ? store.aboutYou.repeats(of: save.text) : store.aboutYou.similar(to: save.text)
            let same = candidates.filter { fact in
                fact.category != .sensitive && fact.aboutSmith == companion && !MemoryDigest.isPast(fact)
                    && (!distinct || (fact.metadata?.occurredAt == save.metadata.occurredAt
                        && AboutYouStore.plainTextMatches(fact.text, save.text)))
            }
            guard !same.isEmpty else { return nil }
            return "Not saved: already in memory, much the same: " + same.prefix(3).map(describe).joined(separator: "; ")
                + ". Use update with its id to extend or change it."
        }
        switch action {
        case .search(let query):
            return MemoryRecall.text(store: store.aboutYou, conversations: store.conversations, query)
        case .read(let references):
            return MemoryRecall.read(store: store.aboutYou, conversations: store.conversations, references: references)
        case .create(let save):
            var metadata = save.metadata
            var related: [UUID] = []
            for relatedRef in save.related {
                guard let relatedFact = named(relatedRef) else { return "No memory \(relatedRef). Search for existing records first." }
                related.append(relatedFact.id)
            }
            var replaced: Fact?
            if let reference = save.supersedes {
                guard let supersededFact = named(reference, allowWordMatch: false) else { return "No memory \(reference) to supersede. Search for existing records first." }
                replaced = supersededFact
                metadata.supersedesID = supersededFact.id
                if !related.contains(supersededFact.id) { related.append(supersededFact.id) }
            }
            if !related.isEmpty { metadata.relatedIDs = related }
            let companion = metadata.subject == .companion
            if metadata.subject == nil { metadata.subject = .user }
            if let same = already(save, companion: companion) { return same }
            let category: Fact.Category = companion ? .smith : .aboutYou
            let fact: Fact
            if save.explicit {
                fact = store.aboutYou.remember(save.text, category: category, metadata: metadata)
                noteWrite()
            } else {
                guard let newFact = store.aboutYou.note(save.text, category: category, day: today, metadata: metadata) else {
                    return store.aboutYou.paused ? "Automatic memory is off, so nothing was saved. (A memory they ask for is saved with explicit: true.)" : "Already known."
                }
                fact = newFact
            }
            store.aboutYou.setTags(fact.id, save.tags)
            if let replaced { store.aboutYou.supersede(replaced.id, by: fact.id) }
            let saved = store.aboutYou.facts.first { savedFact in savedFact.id == fact.id } ?? fact
            showNoted(saved)
            return "Saved \(describe(saved))." + (replaced.map { replacedFact in " \(tag(replacedFact)) is kept, marked superseded." } ?? "")
        case .update(let change):
            guard let fact = named(change.memoryID, allowWordMatch: false) else { return "No memory has the id \(change.memoryID). Search for it first." }
            let isEvent = fact.tagged("event") || fact.metadata?.kinds?.contains("episodic") == true
            if change.text != nil {
                guard change.metadata.evidence != .reflection, !isEvent else {
                    return "Keep the original event as it is. Save the later understanding as a new memory linked to it (create with related_ids)."
                }
                let stated = fact.metadata?.evidence == .explicit || fact.source == .addedByYou || fact.source == .editedByYou || fact.source == .saidInChat
                if stated && change.metadata.evidence != .explicit {
                    return "This memory is something they said. Save an inference as a separate memory, or update with evidence explicit when they corrected it."
                }
            }
            noteWrite()
            conversationNotes.insert(fact.id)
            var changeNotes: [String] = []
            if let text = change.text {
                let old = store.aboutYou.revise(fact.id, text: text) ?? fact.text
                changeNotes.append("\"\(old)\" is now \"\(text)\"")
            }
            if let tags = change.tags {
                store.aboutYou.setTags(fact.id, tags)
                changeNotes.append("tags: " + (tags.isEmpty ? "none" : tags.joined(separator: ", ")))
            }
            if let index = store.aboutYou.facts.firstIndex(where: { storedFact in storedFact.id == fact.id }) {
                var revised = store.aboutYou.facts[index].metadata ?? MemoryMetadata()
                if let evidence = change.metadata.evidence { revised.evidence = evidence; changeNotes.append("evidence: \(evidence.rawValue)") }
                else if change.text != nil { revised.evidence = .observed }
                if let state = change.metadata.state { revised.state = state; changeNotes.append("state: \(state.rawValue)") }
                if let occurredAt = change.metadata.occurredAt { revised.occurredAt = occurredAt }
                store.aboutYou.facts[index].metadata = revised
                store.aboutYou.facts[index].updatedAt = Date()
            }
            return "Updated \(tag(fact)): " + changeNotes.joined(separator: "; ") + "."
        case .associate(let references):
            var ids: [UUID] = [], missing: [String] = []
            for reference in references { if let fact = named(reference) { ids.append(fact.id) } else { missing.append(reference) } }
            guard ids.count >= 2 else { return "Need two memories that exist to associate." + (missing.isEmpty ? "" : " Not found: " + missing.joined(separator: ", ") + ".") }
            noteWrite()
            let linkedCount = store.aboutYou.associate(ids)
            conversationNotes.formUnion(ids)
            return (linkedCount == 0 ? "Already linked." : "Linked \(ids.count) memories.") + (missing.isEmpty ? "" : " Not found: " + missing.joined(separator: ", ") + ".")
        case .remove(let references):
            noteWrite()
            var gone: [String] = [], missing: [String] = []
            for reference in references {
                if let fact = named(reference, allowWordMatch: false), store.aboutYou.delete(fact.id) != nil { gone.append(fact.text) } else { missing.append(reference) }
            }
            var reply = gone.isEmpty ? "Nothing removed." : "Removed \(gone.count): " + gone.map { removedText in "\"\(removedText)\"" }.joined(separator: "; ") + "."
            if !missing.isEmpty { reply += " Not found: " + missing.joined(separator: ", ") + "." }
            return reply
        }
    }
}
