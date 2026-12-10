import Foundation
import Observation
import SmithCore

/// Keeps Smith's memories, letters, conversation summaries and reminders in Chronicles,
/// so every device has the same ones. They're ordinary Chronicles entries in one
/// topic, AI Memory, told apart by their tags and sealed with the account's key like
/// the journal. What's still in Smith's old topics is moved there.
///
/// After every Chronicles sync, and a moment after anything changes here, it
/// compares Chronicles, this device and what both agreed on last time
/// (SmithMerge), then sends this device's changes and takes the rest.
@MainActor @Observable
final class SmithCloud {
    /// What both sides agreed on at the last sync, per account. Kept on the device, encrypted.
    private struct State: Codable {
        var account: String?
        var base: [UUID: String] = [:]
        var remote: [UUID: Int] = [:]
    }
    private static let file = "smith-cloud.smith"
    private var state: State
    /// Chronicles' copy as last seen (entry ids, who made each), for changes made between syncs.
    private var lastRemote: [RemoteSmithRecord] = []
    private var topicIDs: [String: Int] = [:]
    /// Chronicles' copy has been read since this unlock. Until it has, `lastRemote` is
    /// empty because nothing was fetched, not because Chronicles holds nothing: comparing
    /// against it would read every record here as "deleted elsewhere".
    private var remoteKnown = false
    /// A newer copy from Chronicles that arrived while a pass was under way.
    private var queued: (remote: [RemoteSmithRecord], topics: [String: Int])?
    /// Plan-change records still in the old "Smith changes" topic.
    private var legacyChanges: [Int] = []
    /// Entries still in each of Smith's old topics, as of the last sync (for Settings). A topic
    /// at 0 is empty: they can delete it in Chronicles.
    private(set) var legacyLeft: [String: Int] = [:]
    /// Entries they wrote themselves in an old topic that Chronicles won't let Smith move: they
    /// move them to AI Memory in Chronicles.
    private(set) var legacyTheirs: [String: Int] = [:]
    private var running = false
    private var again = false
    private var pending: Task<Void, Never>?

    private(set) var lastProblem: String?

    private let store: SmithStore
    private let writer: () -> ChroniclesWriter?
    private let account: () -> String?
    private let takenTopicIDs: () async -> Set<Int>
    /// Raised by an erase or a sign-out, so a sync that was mid-way doesn't put anything back.
    private var epoch = 0

    init(store: SmithStore, writer: @escaping () -> ChroniclesWriter?, account: @escaping () -> String?,
         takenTopicIDs: @escaping () async -> Set<Int> = { [] }) {
        self.store = store; self.writer = writer; self.account = account; self.takenTopicIDs = takenTopicIDs
        state = EncryptedFile.read(State.self, Self.file) ?? State()
        // Read at the first sync after each unlock (its file opens only while unlocked)
        stateLoaded = false
        store.onSmithDataChanged = { [weak self] in self?.changedHere() }
        store.onErased = { [weak self] in self?.erased() }
    }

    /// A change here: send it shortly (a few quick edits go together).
    private func changedHere() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            // Before the first sync of this unlock there is nothing to compare with: the
            // change stays here, and goes with that sync
            guard !Task.isCancelled, let self, self.remoteKnown else { return }
            await self.reconcile(remote: self.lastRemote, topics: self.topicIDs)
        }
    }

    /// After a Chronicles sync: what Chronicles has now.
    func synced(remote: [RemoteSmithRecord], topics: [String: Int], legacyChanges: [Int] = [], legacyLeft: [String: Int] = [:]) async {
        remoteKnown = true
        self.legacyChanges = legacyChanges
        self.legacyLeft = legacyLeft
        if running { queued = (remote, topics); again = true; return }
        await reconcile(remote: remote, topics: topics)
    }

    private var stateLoaded = false

    /// "Erase everything on this device": forget what was agreed with Chronicles.
    /// Kept, it would read the now-empty device as "everything was deleted here"
    /// and delete every memory and letter from Chronicles at the next sign-in.
    private func erased() {
        pending?.cancel(); pending = nil
        epoch += 1
        state = State(); lastRemote = []; topicIDs = [:]
        remoteKnown = false; queued = nil; legacyChanges = []; legacyLeft = [:]; legacyTheirs = [:]
    }

    func signedOut() {
        lastRemote = []; topicIDs = [:]
        remoteKnown = false; queued = nil; legacyChanges = []; legacyLeft = [:]; legacyTheirs = [:]
        state = State(); stateLoaded = false
        epoch += 1
        pending?.cancel(); pending = nil
    }

    private func reconcile(remote: [RemoteSmithRecord], topics: [String: Int]) async {
        guard let writer = writer(), let account = account() else { return }
        if running { again = true; return }
        running = true
        defer { running = false }

        // Nothing is compared, sent or deleted until this device's own copy is really loaded
        guard store.loaded else { return }
        if !stateLoaded {
            state = EncryptedFile.read(State.self, Self.file) ?? State()
            stateLoaded = true
        }
        let epoch = self.epoch
        // Another account on this device: start its agreement afresh. The memories and
        // letters here belong to the account before, and are not sent to this one.
        if state.account != account {
            if state.account != nil { store.applySmithRecords([]) }
            state = State(account: account)
        }
        // This device's records couldn't be opened: "missing here" must not be read as
        // "deleted here". With no agreement, Chronicles' copy is simply taken.
        if store.smithRecordsUnreadable { state.base = [:] }
        topicIDs = topics
        lastRemote = remote

        let localAtPlan = store.smithRecords
        let plan = SmithMerge.plan(remote: remote, local: localAtPlan, base: state.base)
        // What Chronicles holds, kept up to date as each change below goes through
        var inChronicles = Dictionary(remote.map { ($0.record.id, $0.record) }, uniquingKeysWith: { first, _ in first })
        var entryOf = Dictionary(remote.map { ($0.record.id, $0.entryID) }, uniquingKeysWith: { first, _ in first })
        var base = Dictionary(remote.map { ($0.record.id, $0.record.fingerprint) }, uniquingKeysWith: { first, _ in first })
        var problem: String?
        var keep = plan.keep
        let remoteByEntry = Dictionary(remote.map { ($0.entryID, $0) }, uniquingKeysWith: { first, _ in first })
        // Chronicles wouldn't take a change to one of the person's own entries: its copy
        // comes back here (so the two agree and it isn't tried for ever), and they're told
        func putBack(_ theirCopy: RemoteSmithRecord) {
            if let keptIndex = keep.firstIndex(where: { $0.id == theirCopy.record.id }) { keep[keptIndex] = theirCopy.record } else { keep.append(theirCopy.record) }
            problem = "One you wrote in Chronicles can only be changed there, so it’s back as it was."
        }

        // AI Memory is made the first time something needs to go in it
        func aiMemoryTopic() async -> Int? {
            if let existingTopic = topicIDs[SmithTopics.aiMemory] { return existingTopic }
            do {
                let newTopic = try await writer.createTopic(named: SmithTopics.aiMemory, taken: await takenTopicIDs().union(topicIDs.values))
                topicIDs[SmithTopics.aiMemory] = newTopic
                return newTopic
            } catch { problem = error.localizedDescription; return nil }
        }
        func topicID(for record: SmithRecord) async -> Int? { await aiMemoryTopic() }

        for record in plan.create {
            guard let topic = await topicID(for: record) else { continue }
            do {
                entryOf[record.id] = try await writer.createSmithRecord(record, topicID: topic)
                base[record.id] = record.fingerprint
                inChronicles[record.id] = record
            } catch { problem = error.localizedDescription }   // stays "new here": tried again next time
        }
        for (entryID, record) in plan.update {
            guard let topic = await topicID(for: record) else { continue }
            let theirs = remoteByEntry[entryID]?.owned == false
            do {
                try await writer.updateSmithRecord(entryID: entryID, record, topicID: topic, theirs: theirs)
                base[record.id] = record.fingerprint
                inChronicles[record.id] = record
            } catch ChroniclesError.refused where theirs {
                if let remoteCopy = remoteByEntry[entryID] { putBack(remoteCopy) }
            } catch { problem = error.localizedDescription }   // base unchanged: tried again next time
        }
        let deleted = Set(plan.delete)
        for entryID in plan.delete {
            do {
                try await writer.deleteSmithRecord(entryID: entryID)
            } catch ChroniclesError.notFound {
                // already gone
            } catch ChroniclesError.refused where remoteByEntry[entryID]?.owned == false {
                if let remoteCopy = remoteByEntry[entryID] { putBack(remoteCopy) }
                continue
            } catch {
                problem = error.localizedDescription
                continue
            }
            if let recordID = remoteByEntry[entryID]?.record.id { base[recordID] = nil; entryOf[recordID] = nil; inChronicles[recordID] = nil }
        }
        // A delete that didn't go through stays agreed-on, so it's tried again
        for remoteRecord in remote where deleted.contains(remoteRecord.entryID) && entryOf[remoteRecord.record.id] != nil {
            base[remoteRecord.record.id] = state.base[remoteRecord.record.id] ?? remoteRecord.record.fingerprint
        }

        // What's still in Smith's old topics (and its letters in the old "Letters") moves to AI
        // Memory, once each. One they wrote themselves stays theirs; it only changes topic.
        let touched = Set(plan.update.map(\.entryID)).union(deleted)
        var moved: [String: Int] = [:]
        var theirsLeft: [String: Int] = [:]
        for remoteRecord in remote where remoteRecord.misplaced && !touched.contains(remoteRecord.entryID) {
            guard let topic = await topicID(for: remoteRecord.record) else { break }
            do {
                try await writer.updateSmithRecord(entryID: remoteRecord.entryID, remoteRecord.record, topicID: topic, theirs: !remoteRecord.owned, move: true)
                if let name = remoteRecord.oldTopic { moved[name, default: 0] += 1 }
            } catch ChroniclesError.refused where !remoteRecord.owned {
                // Theirs, and only they can move it: Settings says so (not a sync problem)
                if let name = remoteRecord.oldTopic { theirsLeft[name, default: 0] += 1 }
            } catch { problem = error.localizedDescription }   // still read where it is; tried again next time
        }
        legacyTheirs = theirsLeft
        let changesTopic = legacyChanges.isEmpty ? nil : await aiMemoryTopic()
        if let topic = changesTopic {
            for entryID in legacyChanges {
                do { try await writer.moveChangeRecord(entryID: entryID, topicID: topic); moved[SmithTopics.changes, default: 0] += 1 }
                catch { problem = error.localizedDescription }
            }
            legacyChanges = []
        }
        for (name, movedCount) in moved { if let left = legacyLeft[name] { legacyLeft[name] = max(0, left - movedCount) } }

        // Erased or signed out while this was under way: nothing from it is applied
        guard epoch == self.epoch else { return }
        // Changed here while the requests above were under way (an edit, something new, a
        // delete): this device's newer version stays as it is, and the next pass sends it.
        // Applying the plan as made would quietly put the old version back.
        let before = Dictionary(localAtPlan.map { ($0.id, $0.fingerprint) }, uniquingKeysWith: { first, _ in first })
        let localNow = store.smithRecords
        let now = Dictionary(localNow.map { ($0.id, $0.fingerprint) }, uniquingKeysWith: { first, _ in first })
        let changedMeanwhile = Set(before.keys).union(now.keys).filter { before[$0] != now[$0] }
        if !changedMeanwhile.isEmpty {
            keep.removeAll { changedMeanwhile.contains($0.id) }
            keep += localNow.filter { changedMeanwhile.contains($0.id) }
            again = true
        }
        store.applySmithRecords(keep)
        state.base = base.filter { entryOf[$0.key] != nil }
        state.remote = entryOf
        EncryptedFile.write(state, Self.file)

        // Chronicles as it now is, for the next change made here. (Where a change or a
        // delete didn't go through, it still has what it had: recording this device's
        // version as "agreed" would revert the change next time.)
        let owned = Dictionary(remote.map { ($0.record.id, $0.owned) }, uniquingKeysWith: { first, _ in first })
        let order = remote.map(\.record.id) + plan.create.map(\.id)
        lastRemote = order.compactMap { recordID in
            guard let entry = entryOf[recordID], let record = inChronicles[recordID] else { return nil }
            return RemoteSmithRecord(entryID: entry, record: record, owned: owned[recordID] ?? true)
        }
        lastProblem = problem
        // Everything agreed with Chronicles: files that couldn't be opened are whole again
        if problem == nil { store.smithRecordsRecovered() }

        if again {
            again = false
            let next = queued ?? (lastRemote, topicIDs)
            queued = nil
            running = false
            await reconcile(remote: next.remote, topics: next.topics)
        }
    }
}
