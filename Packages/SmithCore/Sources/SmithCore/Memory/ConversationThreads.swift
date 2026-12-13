import Foundation

/// Open threads: what a conversation left that could naturally come up again (an interview
/// coming up, a decision still being made, an idea meant to be returned to). Kept in AI Memory
/// as notes marked unresolved, written at the end of a conversation (see `WrapUp`), so the
/// opening of a later one knows they exist. Awareness, not an agenda: nothing here asks the
/// companion to follow anything up.
///
/// Lifecycle: open (unresolved) → resolved (kept as history) or superseded; and dormant, which
/// is no state of its own: an open thread nobody has come back to for a while simply stops being
/// shown at the start of a conversation. The memory itself stays, and a search still finds it.
public enum ConversationThreads {
    /// The tag a thread carries, among AI Memory's tags.
    public static let tag = "thread"
    /// Dormant once nothing has touched it for this long…
    static let quietFor: TimeInterval = 21 * 86400
    /// …or once the day it concerns is this far behind.
    static let pastFor: TimeInterval = 14 * 86400

    /// Open threads (and other open notes) still current enough to show, newest first.
    public static func current(_ store: AboutYouStore, now: Date = Date()) -> [Fact] {
        MemoryDigest.available(store).filter { MemoryDigest.isOpen($0) && !isDormant($0, now: now) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    static func isDormant(_ fact: Fact, now: Date) -> Bool {
        if now.timeIntervalSince(max(fact.updatedAt, fact.lastSeen)) > quietFor { return true }
        if let day = fact.metadata?.occurredAt, now.timeIntervalSince(day) > pastFor { return true }
        return false
    }

    /// The threads a wrap-up found, saved; the ones it settled, closed. Learning paused: nothing
    /// new is saved, but settling still applies (it only closes what is there). Returns the ids
    /// of the threads saved.
    /// How much a new open thread must share in words with one still open to be that thread again.
    static let sameThreadOverlap = 0.6

    @discardableResult
    public static func record(_ result: WrapUpResult, in store: inout AboutYouStore, open asked: [Fact], at date: Date = Date()) -> [UUID] {
        // Settled: only threads that were offered to it, matched by their short id
        for settledThread in result.settled {
            guard let settledFact = asked.first(where: { AboutYouStore.shortID($0) == settledThread.threadID.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[] ")) }),
                  let factIndex = store.facts.firstIndex(where: { $0.id == settledFact.id }) else { continue }
            var settledMetadata = store.facts[factIndex].metadata ?? MemoryMetadata()
            // Resolved: kept as history of what happened; superseded: replaced by events
            settledMetadata.state = settledThread.status == .resolved ? .historical : .superseded
            store.facts[factIndex].metadata = settledMetadata
            store.facts[factIndex].updatedAt = date
        }
        var saved: [UUID] = []
        let stillOpen = current(store, now: date)
        for openThread in result.openThreads {
            // Already open in other words (a later wrap-up of the same conversation, or an earlier
            // one): seen again, not added twice, and worded as it stands now (the old wording kept as a
            // revision). Matched by shared words alone: an update of the same thread can differ in "not"
            if let same = stillOpen.first(where: { AboutYouStore.overlap($0.text, openThread.text) >= sameThreadOverlap }),
               let factIndex = store.facts.firstIndex(where: { $0.id == same.id }) {
                if same.text != openThread.text { store.revise(same.id, text: openThread.text, at: date) }
                if let revisedIndex = store.facts.firstIndex(where: { $0.id == same.id }) { store.facts[revisedIndex].lastSeen = date }
                else { store.facts[factIndex].lastSeen = date }
                continue
            }
            var threadMetadata = MemoryMetadata()
            threadMetadata.subject = .user
            threadMetadata.kinds = ["prospective"]
            threadMetadata.evidence = .observed
            threadMetadata.state = .unresolved
            threadMetadata.occurredAt = openThread.day.flatMap(Day.date)
            guard let threadFact = store.note(openThread.text, category: .aboutYou, metadata: threadMetadata, at: date) else { continue }
            store.setTags(threadFact.id, [tag], at: date)
            saved.append(threadFact.id)
        }
        return saved
    }
}
