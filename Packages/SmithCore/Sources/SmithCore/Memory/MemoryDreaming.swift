import Foundation

/// Dreaming: going back over everything remembered, in the background or when they ask, so old
/// details aren't treated as permanent. Duplicates are merged, what is no longer current is marked
/// as history or replaced, wording is brought up to date, related memories are linked, and patterns
/// several memories show become insights. The model proposes; `MemoryMaintenance.validated`
/// checks every proposal before anything changes.
public enum MemoryDreaming {
    /// The most memories in one request: memory of any size is read in batches of this many.
    public static let batchSize = 60
    /// Recent conversations read for what is current now.
    static let conversationsRead = 10
    /// How much two memories must share in words to be pointed out as possibly the same.
    static let likelySameOverlap = 0.5

    /// The memories in batches: each kind (background, interests, projects…) kept together, so
    /// what belongs together is read together, newest first within it.
    public static func batches(_ store: AboutYouStore) -> [[Fact]] {
        let available = MemoryDigest.available(store)
        let bySection = Dictionary(grouping: available) { fact in MemorySummary.section(of: fact)?.rawValue ?? "other" }
        let ordered = bySection.keys.sorted().flatMap { key in
            (bySection[key] ?? []).sorted { first, second in first.updatedAt > second.updatedAt }
        }
        return stride(from: 0, to: ordered.count, by: batchSize).map { start in
            Array(ordered[start..<min(start + batchSize, ordered.count)])
        }
    }

    /// Pairs in a batch that read much alike: pointed out to the model, which decides.
    static func likelySame(_ batch: [Fact]) -> [(Fact, Fact)] {
        var pairs: [(Fact, Fact)] = []
        for firstIndex in batch.indices {
            for secondIndex in batch.indices where secondIndex > firstIndex {
                if AboutYouStore.overlap(batch[firstIndex].text, batch[secondIndex].text) >= likelySameOverlap {
                    pairs.append((batch[firstIndex], batch[secondIndex]))
                }
            }
        }
        return Array(pairs.prefix(40))
    }

    /// One batch as the model reads it: the memories (as for upkeep), pairs that read alike, and
    /// the recent conversations, for what is current now.
    public static func input(_ batch: [Fact], conversations: [ConversationSummary], store: AboutYouStore) -> String {
        var parts = [MemoryMaintenance.lines(for: batch)]
        let pairs = likelySame(batch)
        if !pairs.isEmpty {
            parts.append("Possibly the same (check; similar is not the same):\n" + pairs.map { first, second in
                "[\(AboutYouStore.shortID(first))] and [\(AboutYouStore.shortID(second))]"
            }.joined(separator: "\n"))
        }
        let recent = MemoryDigest.visibleSummaries(conversations, store: store)
            .sorted { first, second in first.updatedAt > second.updatedAt }.prefix(conversationsRead)
        if !recent.isEmpty {
            parts.append("Recent conversations, newest first (for what is current now; not memories to change):\n"
                         + recent.map { summary in "- \(summary.day): " + String(summary.text.prefix(400)) }.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }

    public static func request(_ batch: [Fact], conversations: [ConversationSummary], store: AboutYouStore,
                               model: ClaudeModel, name: String) -> ClaudeRequest? {
        guard batch.count >= 2 else { return nil }
        // Room for a full answer over a batch: a cut-off answer can't be read at all
        var dreamRequest = ClaudeRequest(model: model, maxTokens: 16000, effort: "low",
                                         system: [SystemBlock(MemoryMaintenance.instructions(name: name))],
                                         messages: [["role": "user", "content": .string(input(batch, conversations: conversations, store: store))]],
                                         jsonSchema: MemoryMaintenance.schema)
        // Smith's own upkeep: a pass the model declines is never counted against them
        dreamRequest.countsRefusals = false
        return dreamRequest
    }
}

/// What a dream did, for Settings.
public struct DreamReport: Codable, Sendable, Equatable {
    public var date: Date
    public var merged: Int
    public var retired: Int
    public var updated: Int
    public var insights: Int
    public var linked: Int
    /// Memories filed under a different kind (optional so an earlier report still opens).
    public var refiled: Int?
    /// Parts of memory (batches) whose answer didn't come back or couldn't be read, of all the parts.
    /// (Optional so a report saved before these were kept still opens.)
    public var failedParts: Int?
    public var parts: Int?
    /// Proposals the checks turned down.
    public var declined: Int?
    /// Why the last part that failed didn't come back (the service's error, or that the answer couldn't be read).
    public var problem: String?
    /// Parts whose answer was cut off at its length; what arrived whole was still used.
    public var cutShortParts: Int?
    /// Why a dream that was asked for couldn't start at all.
    public var notStarted: String?

    /// A dream that was asked for and couldn't start.
    public init(date: Date, notStarted: String) {
        self.init(date: date)
        self.notStarted = notStarted
    }

    public init(date: Date, merged: Int = 0, retired: Int = 0, updated: Int = 0, insights: Int = 0, linked: Int = 0) {
        self.date = date; self.merged = merged; self.retired = retired; self.updated = updated
        self.insights = insights; self.linked = linked
    }

    /// Counted from what was applied, with what failed or was turned down.
    public init(date: Date, operations: [MemoryMaintenance.Operation], failedParts: Int = 0, parts: Int = 0, declined: Int = 0,
                problem: String? = nil, cutShortParts: Int = 0) {
        self.init(date: date)
        self.failedParts = failedParts; self.parts = parts; self.declined = declined; self.problem = problem
        self.cutShortParts = cutShortParts
        for operation in operations {
            switch operation {
            case .merge(_, let remove, _): merged += remove.count
            case .state(let ids, _, _): retired += ids.count
            case .update: updated += 1
            case .insight: insights += 1
            case .associate: linked += 1
            case .file(let ids, _): refiled = (refiled ?? 0) + ids.count
            }
        }
    }

    /// "Merged 3 duplicates, retired 5 outdated, updated 2, 2 new insights", or that nothing needed doing.
    public var summary: String {
        let parts = [
            merged > 0 ? "merged \(merged) duplicate\(merged == 1 ? "" : "s")" : nil,
            retired > 0 ? "retired \(retired) outdated" : nil,
            updated > 0 ? "updated \(updated)" : nil,
            insights > 0 ? "\(insights) new insight\(insights == 1 ? "" : "s")" : nil,
            linked > 0 ? "linked \(linked) related" : nil,
            (refiled ?? 0) > 0 ? "refiled \(refiled ?? 0)" : nil,
        ].compactMap { part in part }
        if let notStarted { return "Couldn't dream: \(notStarted)." }
        var sentences: [String] = []
        if let first = parts.first {
            let sentence = parts.joined(separator: ", ")
            sentences.append(first.prefix(1).uppercased() + sentence.dropFirst() + ".")
        }
        let failed = failedParts ?? 0, total = self.parts ?? 0
        if failed > 0 {
            let why = problem.map { reason in " (\(reason))" } ?? ""
            sentences.append(total > 1 ? "\(failed) of \(total) parts of memory didn't come back from the model\(why); try again."
                                       : "The model's answer didn't come back\(why); try again.")
        }
        if let cutShortParts, cutShortParts > 0 {
            sentences.append("The model's answer was cut short; what arrived was used. Dream again for the rest.")
        }
        if let declined, declined > 0 {
            sentences.append("\(declined) proposed change\(declined == 1 ? "" : "s") didn't pass the checks.")
        }
        return sentences.isEmpty ? "Nothing needed changing." : sentences.joined(separator: " ")
    }
}
