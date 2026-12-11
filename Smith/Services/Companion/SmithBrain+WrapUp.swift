import Foundation
import SmithCore

// When a conversation ends or pauses: its summary, the threads it left open, and memory upkeep.
extension SmithBrain {
    func wrapUp(_ transcript: [JSONValue], replacing earlier: UUID? = nil, startedAt: Date? = nil,
                        notes: Set<UUID>? = nil) async {
        let earlier = earlier ?? summaryID
        let name = CompanionName.resolved(store.settings.name)
        let began = startedAt ?? conversationBegan
        // An ongoing transcript can contain erased knowledge. It must not regenerate it
        // as a summary or a newly suggested note after a deletion in that conversation.
        guard !store.aboutYou.erased.contains(where: { erasure in erasure.deletedAt >= began }) else { return }
        // Locked: the conversation stays where it is, in memory; nothing about it is sent anywhere
        guard store.settings.memoryEnabled, chronicles.isUnlocked else { return }
        // (The per-turn notes are Smith's own, not part of what was said)
        let transcript = transcript.filter { message in message["role"]?.string != "system" }
        // The day it took place (relative words become dates now, while they're right), and the
        // threads open when it began, so it can settle them
        let day = Day.key(for: began)
        let openThreads = ConversationThreads.current(store.aboutYou)
        // (The on-device model reads the end of a long conversation; the open threads go in front of that)
        var result = await OnDeviceWrapUp.run(transcript: WrapUp.input(transcript: String(WrapUp.transcript(transcript, name: name).suffix(7000)), openThreads: openThreads),
                                              name: name, today: day)
        if result == nil {
            let summaryRunner = ChatRunner(transport: APIKeys.transport(store.settings), tools: [])
            var request = WrapUp.request(for: transcript, model: store.settings.model, name: name, today: day, openThreads: openThreads)
            // Smith's own errand: a summary the AI declines is never counted against them
            request.countsRefusals = false
            if let text = try? await summaryRunner.complete(request) {
                result = WrapUp.parse(text)
            }
        }
        guard let result else { return }
        guard !store.aboutYou.erased.contains(where: { erasure in erasure.deletedAt >= began }) else { return }
        // Only the summary: the memories themselves he formed during the conversation
        if !result.summary.isEmpty {
            // The summary records the notes of its conversation, so deleting one hides it (and only it)
            let drewOn = Array(notes ?? conversationNotes)
            // The same conversation keeps one summary, brought up to date
            if let earlier, store.conversations.contains(where: { conversation in conversation.id == earlier }) {
                store.editConversation(earlier, text: result.summary, noteIDs: drewOn)
            } else {
                let newSummary = ConversationSummary(day: today, text: result.summary, noteIDs: drewOn)
                store.addConversation(newSummary)
                if !messages.isEmpty { summaryID = newSummary.id }
            }
        }
        // What it left open, in AI Memory for the start of the next conversation; what it settled, closed
        if !result.openThreads.isEmpty || !result.settled.isEmpty {
            var about = store.aboutYou
            ConversationThreads.record(result, in: &about, open: openThreads)
            store.aboutYou = about
        }
        await maintainMemory()
        await refreshMemorySummary()
    }

    /// Memory upkeep (see `MemoryMaintenance`): at most weekly, when memory changed, and only while
    /// he learns on his own. Proposals are checked before anything changes.
    func maintainMemory() async {
        guard store.settings.memoryEnabled, !store.aboutYou.paused, chronicles.isUnlocked, !maintaining,
              APIKeys.ready(store.settings), MemoryMaintenance.due(store.aboutYou) else { return }
        maintaining = true
        defer { maintaining = false }
        let asked = store.aboutYou
        guard let request = MemoryMaintenance.request(asked, model: store.settings.model, name: CompanionName.resolved(store.settings.name)) else { return }
        let maintenanceRunner = ChatRunner(transport: APIKeys.transport(store.settings), tools: [])
        guard let text = try? await maintenanceRunner.complete(request) else { return }
        // Memory changed while it was read (a conversation, a sync): left for the next time
        guard store.aboutYou == asked else { return }
        let operations = MemoryMaintenance.validated(text, store: asked)
        var about = store.aboutYou
        MemoryMaintenance.apply(operations, to: &about)
        store.aboutYou = about
    }

    /// Writes again the sections of the memory summary whose memories changed. Not with every
    /// message: after a conversation's summary, and when the memory page is opened.
    func refreshMemorySummary() async {
        guard store.settings.memoryEnabled, chronicles.isUnlocked, !summaryRefreshing, APIKeys.ready(store.settings) else { return }
        let stale = store.memorySummary.stale(store.aboutYou)
        guard !stale.isEmpty else {
            // Sections whose memories are all gone are dropped (nothing else to write)
            var cache = store.memorySummary; cache.apply([:], store: store.aboutYou)
            if cache != store.memorySummary { store.memorySummary = cache }
            return
        }
        summaryRefreshing = true
        defer { summaryRefreshing = false }
        let name = CompanionName.resolved(store.settings.name)
        let asked = store.aboutYou
        guard let request = MemorySummary.request(asked, sections: stale, model: store.settings.model, name: name) else { return }
        let summaryRunner = ChatRunner(transport: APIKeys.transport(store.settings), tools: [])
        guard let text = try? await summaryRunner.complete(request) else { return }
        let written = MemorySummary.parse(text, asked: stale)
        // Written from the memories as they were when asked: a section whose memories changed
        // meanwhile is left stale (and written next time), never stored as current
        var cache = store.memorySummary
        cache.apply(written, from: asked, now: store.aboutYou)
        store.memorySummary = cache
    }
}
