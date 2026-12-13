import Foundation
import SmithCore

/// Recall for Sam's replies: what can be recalled (saved memories, past conversations, their
/// Chronicles entries, as the settings allow), its vectors brought up to date in the background,
/// and the search. The vectors are sealed in the vault with Smith's other personal files; the
/// work of making them never runs on the main thread.
@MainActor
final class MemoryRecallService {
    static let file = "recall-index.smith"
    /// Not brought up to date more often than this unless asked (it reads every entry again).
    static let refreshInterval: TimeInterval = 120

    private let store: SmithStore
    private let chronicles: ChroniclesConnection
    private var vectors = RecallVectors()
    private var entryItems: [RecallItem] = []
    private var loaded = false
    private var refreshing = false
    private var lastRefresh: Date?

    init(store: SmithStore, chronicles: ChroniclesConnection) {
        self.store = store
        self.chronicles = chronicles
    }

    /// What can be recalled now, from the sources the settings allow.
    func items() -> [RecallItem] {
        let settings = store.settings
        guard settings.memoryEnabled else { return [] }
        var items: [RecallItem] = []
        if settings.referenceSavedMemories { items += RecallIndex.items(from: store.aboutYou, user: SmithContext.userName(store.snapshot)) }
        if settings.referenceChatHistory { items += RecallIndex.items(from: store.conversations, store: store.aboutYou) }
        if settings.referenceChroniclesEntries { items += entryItems }
        return items
    }

    /// Their most recent entries in topics shared with AI (not Smith's own memory topic, not topics
    /// they never want mentioned), newest first, read fresh from Chronicles. None while "Reference
    /// Chronicles entries" is off.
    func recentEntries(limit: Int = 300) async -> [RecallItem] {
        guard store.settings.memoryEnabled, store.settings.referenceChroniclesEntries, chronicles.isUnlocked else { return [] }
        let journal = await chronicles.journal()
        return RecallIndex.items(from: journal.entries, topics: journal.topics,
                                 neverMention: store.settings.neverMentionTopics, limit: limit)
    }

    /// Brings the vectors up to date in the background (at most every couple of minutes unless
    /// `force`): their entries read again from Chronicles, new or changed text turned into vectors,
    /// and the result sealed away.
    func refresh(force: Bool = false) {
        guard store.settings.memoryEnabled, chronicles.isUnlocked, !refreshing else { return }
        if !force, let lastRefresh, Date().timeIntervalSince(lastRefresh) < Self.refreshInterval { return }
        refreshing = true
        Task { [weak self] in
            guard let self else { return }
            self.loadIfNeeded()
            if self.store.settings.referenceChroniclesEntries {
                let journal = await self.chronicles.journal()
                self.entryItems = RecallIndex.items(from: journal.entries, topics: journal.topics,
                                                    neverMention: self.store.settings.neverMentionTopics)
            } else {
                self.entryItems = []
            }
            let everything = self.items()
            let cache = self.vectors
            let updated = await Task.detached(priority: .userInitiated) {
                RecallIndex.updated(cache, for: everything, embedder: OnDeviceEmbedder.shared)
            }.value
            // Locked meanwhile: nothing is kept
            guard self.chronicles.isUnlocked else { self.refreshing = false; return }
            self.vectors = updated
            self.lastRefresh = Date()
            self.refreshing = false
            if updated != cache {
                let file = Self.file
                await Task.detached(priority: .userInitiated) { _ = EncryptedFile.write(updated, file) }.value
            }
        }
    }

    /// What fits the query, off the main thread. `strict`: only what clearly stands out (for a
    /// reply on its own); not strict: likely candidates for the guidance step to choose from.
    func search(_ query: String, limits: RecallIndex.Limits, excluding: Set<String>, strict: Bool) async -> [RecallIndex.Hit] {
        loadIfNeeded()
        let everything = items()
        guard !everything.isEmpty, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let vectors = self.vectors
        return await Task.detached(priority: .userInitiated) {
            RecallIndex.search(query, in: everything, vectors: vectors, embedder: OnDeviceEmbedder.shared,
                               limits: limits, excluding: excluding, strict: strict)
        }.value
    }

    /// Erased: the index file is emptied too.
    func erase() {
        forget()
        _ = EncryptedFile.write(RecallVectors(), Self.file)
    }

    /// Locked or erased: nothing stays in memory.
    func forget() {
        vectors = RecallVectors()
        entryItems = []
        loaded = false
        lastRefresh = nil
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        vectors = EncryptedFile.read(RecallVectors.self, Self.file) ?? RecallVectors()
        loaded = true
    }
}

/// What was recalled for one message: what clearly fits on its own, and the likely candidates the
/// guidance step chooses from.
struct MessageRecall: Sendable {
    var clear: [RecallIndex.Hit] = []
    var candidates: [RecallIndex.Hit] = []
}

/// Memory for one message: the conversation's small core (the first message only), and what was recalled.
struct MessageMemory: Sendable {
    var opening: String?
    var recall = MessageRecall()
}
