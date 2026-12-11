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
    /// The connection's writer and account (nil while locked), set by `connect`.
    @ObservationIgnored private var writer: () -> ChroniclesWriter? = { nil }
    @ObservationIgnored private var account: () -> String? = { nil }
    @ObservationIgnored private var takenTopicIDs: () async -> Set<Int> = { [] }
    /// Raised by an erase or a sign-out, so a sync that was mid-way doesn't put anything back.
    private var epoch = 0

    init(store: SmithStore) {
        self.store = store
        state = EncryptedFile.read(State.self, Self.file) ?? State()
        // Read at the first sync after each unlock (its file opens only while unlocked)
        stateLoaded = false
        store.onSmithDataChanged = { [weak self] in self?.changedHere() }
        store.onErased = { [weak self] in self?.erased() }
    }

    /// Where the writer and the account come from (the connection, once it is set up).
    func connect(writer: @escaping () -> ChroniclesWriter?, account: @escaping () -> String?,
                 takenTopicIDs: @escaping () async -> Set<Int> = { [] }) {
        self.writer = writer; self.account = account; self.takenTopicIDs = takenTopicIDs
    }

    /// A change here waits this long before it is sent (a few quick edits go together).
    private static let sendDelay: Duration = .seconds(2)

    /// A change here: send it shortly (a few quick edits go together).
    private func changedHere() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: Self.sendDelay)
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
        queued = nil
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

    /// At most this many passes one after another. A change made here during the last one
    /// waits for the next change or sync rather than keeping Smith busy for ever.
    private static let mostPassesInARow = 3

    /// Runs passes until nothing changed meanwhile (at most `mostPassesInARow`).
    private func reconcile(remote: [RemoteSmithRecord], topics: [String: Int]) async {
        if running { again = true; return }
        running = true
        defer { running = false; again = false }
        var next: (remote: [RemoteSmithRecord], topics: [String: Int])? = (remote, topics)
        var passes = 0
        while let pass = next, passes < Self.mostPassesInARow {
            passes += 1
            again = false
            guard await reconcileOnce(remote: pass.remote, topics: pass.topics), again else { return }
            next = queued ?? (lastRemote, topicIDs)
            queued = nil
        }
        // Still changing after the last pass allowed: tried again shortly, not at once
        if again { changedHere() }
    }

    /// What one pass knows of Chronicles, kept up to date as each change goes through.
    private struct PassState {
        /// What Chronicles holds, by record id.
        var inChronicles: [UUID: SmithRecord]
        /// Each record's entry in Chronicles.
        var entryOf: [UUID: Int]
        /// What both sides agree on after this pass.
        var base: [UUID: String]
        /// The records this device holds after this pass.
        var keep: [SmithRecord]
        var problem: String?
        let remoteByEntry: [Int: RemoteSmithRecord]

        init(remote: [RemoteSmithRecord], keep: [SmithRecord]) {
            inChronicles = Dictionary(remote.map { ($0.record.id, $0.record) }, uniquingKeysWith: { first, _ in first })
            entryOf = Dictionary(remote.map { ($0.record.id, $0.entryID) }, uniquingKeysWith: { first, _ in first })
            base = Dictionary(remote.map { ($0.record.id, $0.record.fingerprint) }, uniquingKeysWith: { first, _ in first })
            remoteByEntry = Dictionary(remote.map { ($0.entryID, $0) }, uniquingKeysWith: { first, _ in first })
            self.keep = keep
        }

        /// Chronicles wouldn't take a change to one of the person's own entries: its copy
        /// comes back here (so the two agree and it isn't tried for ever), and they're told.
        mutating func putBack(_ theirCopy: RemoteSmithRecord) {
            if let keptIndex = keep.firstIndex(where: { $0.id == theirCopy.record.id }) { keep[keptIndex] = theirCopy.record } else { keep.append(theirCopy.record) }
            problem = "One you wrote in Chronicles can only be changed there, so it’s back as it was."
        }
    }

    /// One pass: compare, send this device's changes, take the rest. False when it stopped
    /// early (locked, not loaded yet, or erased or signed out meanwhile).
    private func reconcileOnce(remote fullRemote: [RemoteSmithRecord], topics: [String: Int]) async -> Bool {
        guard let writer = writer(), let account = account() else { return false }
        // Nothing is compared, sent or deleted until this device's own copy is really loaded
        guard store.loaded else { return false }
        prepareState(for: account)
        let epoch = self.epoch
        topicIDs = topics
        var duplicateProblem: String?
        let remote = await withoutDuplicates(fullRemote, writer, problem: &duplicateProblem)
        lastRemote = remote

        let localAtPlan = store.smithRecords
        let plan = SmithMerge.plan(remote: remote, local: localAtPlan, base: state.base)
        var pass = PassState(remote: remote, keep: plan.keep)
        pass.problem = duplicateProblem
        await sendCreates(plan.create, writer, &pass)
        await sendUpdates(plan.update, writer, &pass)
        let deleted = await sendDeletes(plan.delete, remote: remote, writer, &pass)
        // What's still in Smith's old topics (and its letters in the old "Letters") moves to AI
        // Memory, once each. One they wrote themselves stays theirs; it only changes topic.
        var moved = await moveMisplaced(remote, touched: Set(plan.update.map(\.entryID)).union(deleted), writer, &pass)
        await moveLegacyChanges(writer, &pass, moved: &moved)
        for (name, movedCount) in moved { if let left = legacyLeft[name] { legacyLeft[name] = max(0, left - movedCount) } }

        // Erased or signed out while this was under way: nothing from it is applied
        guard epoch == self.epoch else { return false }
        keepWhatChangedMeanwhile(since: localAtPlan, &pass)
        store.applySmithRecords(pass.keep)
        state.base = pass.base.filter { pass.entryOf[$0.key] != nil }
        state.remote = pass.entryOf
        EncryptedFile.write(state, Self.file)
        rememberChronicles(remote: remote, created: plan.create, pass)
        lastProblem = pass.problem
        // Everything agreed with Chronicles: files that couldn't be opened are whole again
        if pass.problem == nil { store.smithRecordsRecovered() }
        return true
    }

    /// This device's agreement, read once per unlock, and started afresh for another account.
    private func prepareState(for account: String) {
        if !stateLoaded {
            state = EncryptedFile.read(State.self, Self.file) ?? State()
            stateLoaded = true
        }
        // Another account on this device: start its agreement afresh. The memories and
        // letters here belong to the account before, and are not sent to this one.
        if state.account != account {
            if state.account != nil { store.applySmithRecords([]) }
            state = State(account: account)
        }
        // This device's records couldn't be opened: "missing here" must not be read as
        // "deleted here". With no agreement, Chronicles' copy is simply taken.
        if store.smithRecordsUnreadable { state.base = [:] }
    }

    /// Copies of one record (the same smithId on more than one entry, as an interrupted or
    /// repeated create can leave): the newest (first: the list comes newest first) is the
    /// record. The other copies Smith made itself are deleted; a copy the person made stays
    /// in Chronicles, untouched, and is not read as the record.
    private func withoutDuplicates(_ remote: [RemoteSmithRecord], _ writer: ChroniclesWriter, problem: inout String?) async -> [RemoteSmithRecord] {
        var seenRecordIDs = Set<UUID>()
        var unique: [RemoteSmithRecord] = []
        for remoteRecord in remote {
            if seenRecordIDs.insert(remoteRecord.record.id).inserted { unique.append(remoteRecord); continue }
            guard remoteRecord.owned else { continue }
            do { try await writer.deleteSmithRecord(entryID: remoteRecord.entryID) }
            catch ChroniclesError.notFound { /* already gone */ }
            catch { problem = error.localizedDescription }
        }
        return unique
    }

    /// AI Memory, made the first time something needs to go in it.
    private func aiMemoryTopic(_ writer: ChroniclesWriter, _ pass: inout PassState) async -> Int? {
        if let existingTopic = topicIDs[SmithTopics.aiMemory] { return existingTopic }
        do {
            let newTopic = try await writer.createTopic(named: SmithTopics.aiMemory, taken: await takenTopicIDs().union(topicIDs.values))
            topicIDs[SmithTopics.aiMemory] = newTopic
            return newTopic
        } catch { pass.problem = error.localizedDescription; return nil }
    }

    private func sendCreates(_ records: [SmithRecord], _ writer: ChroniclesWriter, _ pass: inout PassState) async {
        for record in records {
            guard let topic = await aiMemoryTopic(writer, &pass) else { continue }
            do {
                pass.entryOf[record.id] = try await writer.createSmithRecord(record, topicID: topic)
                pass.base[record.id] = record.fingerprint
                pass.inChronicles[record.id] = record
            } catch { pass.problem = error.localizedDescription }   // stays "new here": tried again next time
        }
    }

    private func sendUpdates(_ updates: [(entryID: Int, record: SmithRecord)], _ writer: ChroniclesWriter, _ pass: inout PassState) async {
        for (entryID, record) in updates {
            guard let topic = await aiMemoryTopic(writer, &pass) else { continue }
            let theirs = pass.remoteByEntry[entryID]?.owned == false
            do {
                try await writer.updateSmithRecord(entryID: entryID, record, topicID: topic, theirs: theirs)
                pass.base[record.id] = record.fingerprint
                pass.inChronicles[record.id] = record
            } catch ChroniclesError.refused where theirs {
                if let remoteCopy = pass.remoteByEntry[entryID] { pass.putBack(remoteCopy) }
            } catch { pass.problem = error.localizedDescription }   // base unchanged: tried again next time
        }
    }

    /// Deletes what was deleted here. Returns the entries it was asked to delete.
    private func sendDeletes(_ entryIDs: [Int], remote: [RemoteSmithRecord], _ writer: ChroniclesWriter, _ pass: inout PassState) async -> Set<Int> {
        for entryID in entryIDs {
            do {
                try await writer.deleteSmithRecord(entryID: entryID)
            } catch ChroniclesError.notFound {
                // already gone
            } catch ChroniclesError.refused where pass.remoteByEntry[entryID]?.owned == false {
                if let remoteCopy = pass.remoteByEntry[entryID] { pass.putBack(remoteCopy) }
                continue
            } catch {
                pass.problem = error.localizedDescription
                continue
            }
            if let recordID = pass.remoteByEntry[entryID]?.record.id { pass.base[recordID] = nil; pass.entryOf[recordID] = nil; pass.inChronicles[recordID] = nil }
        }
        let deleted = Set(entryIDs)
        // A delete that didn't go through stays agreed-on, so it's tried again
        for remoteRecord in remote where deleted.contains(remoteRecord.entryID) && pass.entryOf[remoteRecord.record.id] != nil {
            pass.base[remoteRecord.record.id] = state.base[remoteRecord.record.id] ?? remoteRecord.record.fingerprint
        }
        return deleted
    }

    /// Moves what's still in Smith's old topics to AI Memory. Returns how many moved from each.
    private func moveMisplaced(_ remote: [RemoteSmithRecord], touched: Set<Int>, _ writer: ChroniclesWriter, _ pass: inout PassState) async -> [String: Int] {
        var moved: [String: Int] = [:]
        var theirsLeft: [String: Int] = [:]
        for remoteRecord in remote where remoteRecord.misplaced && !touched.contains(remoteRecord.entryID) {
            guard let topic = await aiMemoryTopic(writer, &pass) else { break }
            do {
                try await writer.updateSmithRecord(entryID: remoteRecord.entryID, remoteRecord.record, topicID: topic, theirs: !remoteRecord.owned, move: true)
                if let name = remoteRecord.oldTopic { moved[name, default: 0] += 1 }
            } catch ChroniclesError.refused where !remoteRecord.owned {
                // Theirs, and only they can move it: Settings says so (not a sync problem)
                if let name = remoteRecord.oldTopic { theirsLeft[name, default: 0] += 1 }
            } catch { pass.problem = error.localizedDescription }   // still read where it is; tried again next time
        }
        legacyTheirs = theirsLeft
        return moved
    }

    /// Plan-change records still in the old "Smith changes" topic go to AI Memory.
    private func moveLegacyChanges(_ writer: ChroniclesWriter, _ pass: inout PassState, moved: inout [String: Int]) async {
        guard !legacyChanges.isEmpty, let topic = await aiMemoryTopic(writer, &pass) else { return }
        for entryID in legacyChanges {
            do { try await writer.moveChangeRecord(entryID: entryID, topicID: topic); moved[SmithTopics.changes, default: 0] += 1 }
            catch { pass.problem = error.localizedDescription }
        }
        legacyChanges = []
    }

    /// Changed here while the requests were under way (an edit, something new, a delete):
    /// this device's newer version stays as it is, and the next pass sends it. Applying the
    /// plan as made would quietly put the old version back.
    private func keepWhatChangedMeanwhile(since localAtPlan: [SmithRecord], _ pass: inout PassState) {
        let before = Dictionary(localAtPlan.map { ($0.id, $0.fingerprint) }, uniquingKeysWith: { first, _ in first })
        let localNow = store.smithRecords
        let now = Dictionary(localNow.map { ($0.id, $0.fingerprint) }, uniquingKeysWith: { first, _ in first })
        let changedMeanwhile = Set(before.keys).union(now.keys).filter { before[$0] != now[$0] }
        guard !changedMeanwhile.isEmpty else { return }
        pass.keep.removeAll { changedMeanwhile.contains($0.id) }
        pass.keep += localNow.filter { changedMeanwhile.contains($0.id) }
        again = true
    }

    /// Chronicles as it now is, for the next change made here. (Where a change or a delete
    /// didn't go through, it still has what it had: recording this device's version as
    /// "agreed" would revert the change next time.)
    private func rememberChronicles(remote: [RemoteSmithRecord], created: [SmithRecord], _ pass: PassState) {
        let owned = Dictionary(remote.map { ($0.record.id, $0.owned) }, uniquingKeysWith: { first, _ in first })
        let order = remote.map(\.record.id) + created.map(\.id)
        lastRemote = order.compactMap { recordID in
            guard let entry = pass.entryOf[recordID], let record = pass.inChronicles[recordID] else { return nil }
            return RemoteSmithRecord(entryID: entry, record: record, owned: owned[recordID] ?? true)
        }
    }
}
