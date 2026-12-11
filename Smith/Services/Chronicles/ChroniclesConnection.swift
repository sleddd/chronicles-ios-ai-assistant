import Foundation
import Observation
import CryptoKit
import LocalAuthentication
import SmithCore

/// Smith as a Chronicles app. Your Chronicles password unlocks it; the session
/// token and the master key live in memory while it's unlocked, and locking (the
/// button, auto-lock, quitting) wipes them from memory. Without quick unlock that
/// also ends the session; with it, a copy sealed to this device's Secure Enclave
/// (opened only by Face ID / Touch ID) keeps the session for the next unlock.
@MainActor @Observable
final class ChroniclesConnection {
    enum State: Equatable {
        /// Never set up: Smith runs from an Export All import, if any.
        case notSetUp
        case locked
        case unlocking
        case needsCode
        case unlocked
    }

    struct Undoable: Identifiable, Equatable {
        let id = UUID()
        let summary: String
        let action: UndoAction
        let expires: Date
    }

    private(set) var state: State
    private(set) var lastError: String?
    private(set) var lastSync: Date?
    private(set) var syncing = false
    private(set) var hiddenTopicIDs: Set<Int> = []
    /// Features kept from AI in Chronicles ("habits", "doses"…), as last read.
    private(set) var hiddenFeatures: Set<String> = []
    /// Their own background photo from Chronicles (a JPEG), while that is their background.
    /// Kept in memory only, and forgotten on lock.
    private(set) var wallpaperPhoto: Data?
    private(set) var undoables: [Undoable] = []
    @ObservationIgnored private var mealLogs = MealLogReceipts()
    /// Chronicles is moving the journal to a new key; sync waits and tries again.
    private(set) var rekeying = false

    private let store: SmithStore
    private var session: ChroniclesSession?
    private var sync: ChroniclesLiveSync?
    private var client: ChroniclesClient?
    private var pending: (token: String, email: String, password: String)?
    /// The password waits here only while the code screen is up, and not for long.
    private var pendingExpiry: Task<Void, Never>?
    private static let codeWait: Duration = .seconds(10 * 60)
    private var refreshTask: Task<Void, Never>?
    /// On a clock that keeps running while the device sleeps and doesn't move when the
    /// date is changed, so neither a long sleep nor a set-back clock postpones the lock.
    private var lastActivity = ContinuousClock.now

    static let defaultServer = "https://mydailychronicles.com"

    /// Memories, letters and summaries, kept in Chronicles so every device has the same.
    @ObservationIgnored private(set) var cloud: SmithCloud!

    init(store: SmithStore) {
        self.store = store
        state = store.settings.chroniclesEmail == nil ? .notSetUp : .locked
        cloud = SmithCloud(store: store,
                           writer: { [unowned self] in
                               if let session = self.session, let client = self.client { ChroniclesWriter(client: client, session: session) } else { nil }
                           },
                           account: { [unowned self] in self.isUnlocked ? self.store.settings.chroniclesEmail : nil },
                           takenTopicIDs: { [unowned self] in await self.sync?.knownTopicIDs() ?? [] })
    }

    /// Called whenever Smith locks, so whatever is under way elsewhere (a reply, speech) stops too.
    @ObservationIgnored var onLock: (() -> Void)?
    /// The AI selected in Chronicles arrived or changed.
    @ObservationIgnored var onAIChoiceChanged: (() -> Void)?
    /// The writer for the session as it is right now (nil once locked).
    private var liveWriter: ChroniclesWriter? {
        if let session, let client { ChroniclesWriter(client: client, session: session) } else { nil }
    }
    /// Wellness check-ins made this session that the sync hasn't brought back yet, by day.
    @ObservationIgnored private var newWellness: [String: Int] = [:]

    /// The store was loaded after launch (it couldn't be read then): the account may be known after all.
    func storeLoaded() {
        if state == .notSetUp, store.settings.chroniclesEmail != nil { state = .locked }
    }

    var isUnlocked: Bool { state == .unlocked }
    /// The account this device is set up for (remembered while locked).
    var accountEmail: String? { store.settings.chroniclesEmail }
    /// Smith only works connected to Chronicles: until it's signed in and unlocked,
    /// only the connect / unlock screen shows.
    var isLocked: Bool { state != .unlocked }

    private func makeClient() throws -> ChroniclesClient {
        guard let url = URL(string: store.settings.chroniclesServer ?? Self.defaultServer), url.scheme == "https" || url.host == "localhost" || url.host == "127.0.0.1" else {
            throw ChroniclesError.badURL
        }
        return ChroniclesClient(transport: URLSessionChroniclesTransport(baseURL: url))
    }

    // MARK: unlock / lock

    func unlock(email: String, password: String) async {
        lastError = nil
        state = .unlocking
        do {
            let newClient = try makeClient()
            switch try await newClient.signIn(email: email, password: password) {
            case .unlocked(let newSession): await opened(newSession, client: newClient)
            case .needsCode(let token):
                client = newClient
                pending = (token, email, password)
                state = .needsCode
                pendingExpiry?.cancel()
                pendingExpiry = Task { [weak self] in
                    try? await Task.sleep(for: Self.codeWait)
                    guard !Task.isCancelled, let self, self.state == .needsCode else { return }
                    self.cancelCode()
                    self.lastError = "That took a while, so sign in again."
                }
            }
        } catch {
            lastError = error.localizedDescription
            state = store.settings.chroniclesEmail == nil ? .notSetUp : .locked
        }
    }

    func submitCode(_ code: String) async {
        guard let pendingSignIn = pending, let client else { return }
        lastError = nil
        state = .unlocking
        do {
            let newSession = try await client.finishTwoFactor(pendingToken: pendingSignIn.token, code: code, email: pendingSignIn.email, password: pendingSignIn.password)
            clearPending()
            await opened(newSession, client: client)
        } catch {
            lastError = error.localizedDescription
            state = .needsCode
        }
    }

    func cancelCode() {
        clearPending()
        state = .locked
    }

    private func clearPending() {
        pending = nil
        pendingExpiry?.cancel(); pendingExpiry = nil
    }

    private func opened(_ newSession: ChroniclesSession, client newClient: ChroniclesClient) async {
        // Another account than last time: the Face ID / Touch ID copy was the other person's
        if let previous = store.settings.chroniclesEmail, !Self.sameAccount(previous, newSession.email) { Self.forgetQuickUnlock() }
        session = newSession
        client = newClient
        let sameAccount = store.settings.chroniclesPrivacyAccount == newSession.email
        sync = ChroniclesLiveSync(client: newClient, session: newSession, rememberedPrivacy: sameAccount ? store.settings.chroniclesPrivacy : nil,
                                  aiConfigRevision: sameAccount ? store.settings.chroniclesAIConfigRev : 0)
        // What Smith saved for this account opens now, and only now
        store.openVault(newSession.vaultKey)
        store.updateLocalSettings { settings in settings.chroniclesEmail = newSession.email }
        state = .unlocked
        if store.settings.quickUnlock { saveQuickUnlock(newSession) }
        noteActivity()
        await refresh()
        startRefreshLoop()
    }

    /// Wipes the key and token from memory. Without quick unlock, the session
    /// ends on the server too; with it, the session stays so Face ID / Touch ID
    /// can open it again (until it idles out, expires or is revoked).
    func lock() {
        refreshTask?.cancel(); refreshTask = nil
        let keepForQuickUnlock = store.settings.quickUnlock && Self.hasQuickUnlock
        if !keepForQuickUnlock {
            if let session, let client { Task { await client.signOut(session) } }
            Self.forgetQuickUnlock()
        }
        session = nil; sync = nil
        clearPending()
        newWellness = [:]; failedRefreshes = 0
        wallpaperPhoto = nil
        onLock?()
        cloud.signedOut()
        store.closeVault()
        undoables = []
        mealLogs = MealLogReceipts()
        APIKeys.setChroniclesAI(nil)
        if state != .notSetUp { state = .locked }
    }

    /// Ends the Chronicles session completely (even with Face ID unlock on) and
    /// goes back to the password screen. The account email is remembered.
    func signOut() {
        Self.forgetQuickUnlock()
        lock()
    }

    /// Show the sign-in screen to connect for the first time.
    func beginSetup() {
        lastError = nil
        state = .locked
    }

    /// Forget the account on this device (back to Export All imports).
    func disconnect() {
        if let session, let client { Task { await client.signOut(session) } }
        Self.forgetQuickUnlock()
        lock()
        store.updateLocalSettings { settings in settings.chroniclesEmail = nil }
        state = .notSetUp
    }

    /// A fresh start with Chronicles: signs out, forgets the account on this
    /// device and deletes the Chronicles data Smith kept. Memory and letters stay.
    func removeChroniclesData() {
        disconnect()
        store.clearChroniclesData()
        hiddenTopicIDs = []; hiddenFeatures = []
        lastSync = nil
        lastError = nil
    }

    #if DEBUG
    /// Screenshots only: shows the app as if signed in (no session, nothing syncs).
    func debugShowAsUnlocked() { state = .unlocked }
    #endif

    func noteActivity() { lastActivity = .now }

    /// Called by the refresh loop while Smith is in front, when it comes forward
    /// or goes to the background, and before anything Siri asks is answered.
    func checkAutoLock() {
        guard state == .unlocked else { return }
        let minutes = store.settings.autoLockMinutes
        guard minutes > 0 else { return }
        if lastActivity.duration(to: .now) > .seconds(minutes * 60) { lock() }
    }

    // MARK: quick unlock (Face ID / Touch ID, within one Chronicles session)

    private static let quickUnlockFile = "quick-unlock.se"
    static var hasQuickUnlock: Bool { SecureEnclaveVault.exists(quickUnlockFile) }
    static var quickUnlockAvailable: Bool { SecureEnclaveVault.isAvailable && SecureEnclaveVault.hasBiometry }

    /// "Touch ID", "Face ID", "Optic ID" or "your passcode".
    static var biometryName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "your passcode"
        }
    }

    /// Seals the session token and key to the Secure Enclave (presence lock). Nothing else keeps them.
    private func saveQuickUnlock(_ unlockedSession: ChroniclesSession) {
        let payload: JSONValue = ["email": .string(unlockedSession.email), "token": .string(unlockedSession.token), "key": .string(unlockedSession.keyData.base64EncodedString())]
        guard let data = try? payload.encoded() else { return }
        try? SecureEnclaveVault.store(data, name: Self.quickUnlockFile, lock: .presence)
    }

    static func forgetQuickUnlock() {
        try? SecureEnclaveVault.store(nil, name: quickUnlockFile, lock: .presence)
    }

    /// Turn quick unlock on or off from Settings.
    func setQuickUnlock(_ enabled: Bool) {
        store.updateLocalSettings { settings in settings.quickUnlock = enabled }
        if enabled, let session { saveQuickUnlock(session) } else if !enabled { Self.forgetQuickUnlock() }
    }

    /// Two emails name the same account (as Chronicles compares them: case and spaces aside).
    static func sameAccount(_ first: String, _ second: String) -> Bool {
        first.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == second.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Face ID / Touch ID opens the sealed copy; the session is checked with Chronicles before use.
    /// `account`: the email typed on the lock screen. The copy opens only that account: Face ID /
    /// Touch ID never signs someone into an account other than the one they asked for.
    func quickUnlock(for account: String) async {
        guard Self.hasQuickUnlock, state == .locked else { return }
        lastError = nil
        state = .unlocking
        let name = store.settings.name
        // The system prompt blocks until answered: off the main thread
        let file = Self.quickUnlockFile
        // The fingerprint or face is asked for here, where a cancel is plainly a cancel
        // (the Secure Enclave reports every failure alike). Cancelled or not recognised:
        // the copy is kept, to try again. Only a copy that then won't open is forgotten.
        let context = LAContext()
        context.localizedFallbackTitle = ""
        guard (try? await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Unlock \(name)")) == true else {
            state = .locked
            return
        }
        let attempt = await Task.detached { () -> Result<Data?, Error> in
            Result { try SecureEnclaveVault.load(name: file, lock: .presence, reason: "Unlock \(name)", context: context) }
        }.value
        let opened: Data?
        switch attempt {
        case .success(let sealedCopy): opened = sealedCopy
        case .failure:
            opened = nil
            // A new fingerprint was enrolled, or the copy was sealed under the older rule
            Self.forgetQuickUnlock()
            lastError = "Unlock with your password this once; \(Self.biometryName) will work again after that."
        }
        guard let data = opened, let saved = try? JSONValue.parse(data), let email = saved["email"]?.string, let token = saved["token"]?.string,
              let keyText = saved["key"]?.string, let keyData = Data(base64Encoded: keyText) else {
            state = .locked
            return
        }
        guard Self.sameAccount(email, account) else {
            lastError = "\(Self.biometryName) is set up for another account. Sign in with your password."
            state = .locked
            return
        }
        do {
            let newClient = try makeClient()
            let newSession = ChroniclesSession(email: email, token: token, keys: [SymmetricKey(data: keyData)])
            // Only a session Chronicles says has ended is forgotten. Offline, busy or slow:
            // the sealed copy stays, to try again
            try await newSession.checkAlive(newClient)
            await self.opened(newSession, client: newClient)
        } catch ChroniclesError.locked {
            Self.forgetQuickUnlock()
            lastError = "That session has ended. Unlock with your password."
            state = .locked
        } catch {
            lastError = error.localizedDescription
            state = .locked
        }
    }

    // MARK: sync

    private func startRefreshLoop() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            // Changes made in Chronicles (or on the other device) arrive on their own:
            // every 20 seconds one light "anything new?" request, and a sync only when
            // there is. Doses, bills and settings aren't in that feed, so every 5 minutes anyway.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard let self, !Task.isCancelled else { return }
                self.checkAutoLock()
                guard self.state == .unlocked, !self.syncing, let sync = self.sync else { continue }
                // After a failure (offline, the day's limit): 1 minute, then 2, 4, up to 10
                if self.failedRefreshes > 0,
                   Date().timeIntervalSince(self.lastAttempt) < min(600, 30 * pow(2, Double(min(self.failedRefreshes, 6)))) { continue }
                let every: TimeInterval = self.rekeying ? 2 * 60 : 5 * 60
                var due = Date().timeIntervalSince(self.lastSync ?? .distantPast) > every
                if !due && !self.rekeying { due = await sync.hasChanges() }
                if due { await self.refresh() }
            }
        }
    }

    // MARK: AI standing (shared with Chronicles: consent, the refusal ladder, the anonymized id)

    func aiStatus() async throws -> AIChatStatus {
        guard let session, let client else { throw ChroniclesError.locked }
        return try await client.aiStatus(session)
    }

    func confirmAIConsent() async throws -> AIChatStatus {
        guard let session, let client else { throw ChroniclesError.locked }
        return try await client.confirmAIConsent(session)
    }

    func reportAIRefusal() async throws -> AIChatStatus {
        guard let session, let client else { throw ChroniclesError.locked }
        return try await client.reportAIRefusal(session)
    }

    @ObservationIgnored private var refreshAgain = false

    /// Before a tool reads: Smith's copy brought up to date. A sync already under way is waited
    /// for (up to 20 seconds); otherwise one is made unless the last was moments ago.
    func refreshIfStale(olderThan seconds: TimeInterval = 5) async {
        guard state == .unlocked, sync != nil else { return }
        var waited = 0
        while syncing && waited < 200 && Date().timeIntervalSince(syncStarted) < Self.stuckAfter {
            try? await Task.sleep(for: .milliseconds(100)); waited += 1
        }
        if let last = lastSync, Date().timeIntervalSince(last) < seconds { return }
        await refresh()
    }

    /// Pulls what changed. Journal entries are summarized on the device as they
    /// arrive (for the digest) and held in memory, for Smith to read and search, until
    /// the next lock.
    ///
    /// A sync that hasn't finished after `stuckAfter` seconds is taken to be stuck (a request
    /// that never came back): a new one goes ahead, and whatever the stuck one brings, if it
    /// ever finishes, is not kept. Otherwise one stuck sync would stop every later one.
    func refresh() async {
        guard let sync else { return }
        if syncing, Date().timeIntervalSince(syncStarted) < Self.stuckAfter { refreshAgain = true; return }
        syncGeneration += 1
        let generation = syncGeneration
        // Still the newest sync (a newer one went ahead if this one was taken to be stuck)
        var current: Bool { generation == syncGeneration }
        defer {
            if current, refreshAgain { refreshAgain = false; Task { await self.refresh() } }
        }
        syncing = true
        syncStarted = Date()
        lastAttempt = Date()
        defer { if current { syncing = false } }
        do {
            let pulled = try await sync.refresh()
            // Locked (or signed in afresh) while this was under way: nothing from it is kept.
            // Otherwise the account's Anthropic key would be put back in memory after the lock.
            // Taken to be stuck meanwhile: a newer sync has it in hand.
            guard current, self.sync === sync, state == .unlocked else { return }
            hiddenTopicIDs = pulled.hiddenTopicIDs
            hiddenFeatures = pulled.hiddenFeatures
            if let sealedPrivacy = pulled.sealedPrivacy, sealedPrivacy != store.settings.chroniclesPrivacy || store.settings.chroniclesPrivacyAccount != store.settings.chroniclesEmail {
                store.updateLocalSettings { settings in settings.chroniclesPrivacy = sealedPrivacy; settings.chroniclesPrivacyAccount = settings.chroniclesEmail }
            }
            if pulled.aiConfigRevision != store.settings.chroniclesAIConfigRev {
                store.updateLocalSettings { settings in settings.chroniclesAIConfigRev = pulled.aiConfigRevision }
            }
            // The AI selected in Chronicles (In-App AI): provider, model and keys, in memory while unlocked
            let followedBefore = APIKeys.followed
            APIKeys.setChroniclesAI(pulled.ai)
            if APIKeys.followed != followedBefore { onAIChoiceChanged?() }
            // Chronicles' home city, for the weather (kept, so it still works while locked)
            if let home = pulled.homePlace, home != store.settings.chroniclesHome {
                store.updateLocalSettings { settings in settings.chroniclesHome = home }
            }
            // The wallpaper chosen in Chronicles, for the dashboard (a read that finds none clears it)
            if pulled.wallpaper != store.settings.chroniclesWallpaper {
                store.updateLocalSettings { settings in settings.chroniclesWallpaper = pulled.wallpaper }
            }
            if pulled.wallpaperPhoto != wallpaperPhoto { wallpaperPhoto = pulled.wallpaperPhoto }
            // The accent chosen in Chronicles (a read that finds none goes back to the default)
            if pulled.accentColor != store.settings.chroniclesAccent {
                store.updateLocalSettings { settings in settings.chroniclesAccent = pulled.accentColor }
            }
            let existing = Dictionary(store.journal.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let updated = await JournalVaultBuilder.records(for: pulled.journal, existing: existing,
                                                            neverMention: store.settings.neverMentionTopics,
                                                            summarizer: OnDeviceJournalSummarizer())
            // Locked, or another account signed in, while the summaries were made: nothing
            // of this account's is put back in memory (or saved under the other's key)
            guard current, self.sync === sync, state == .unlocked else { return }
            var merged = pulled.isFullLoad ? [:] : existing
            for record in updated { merged[record.id] = record }
            for removedID in pulled.removedJournalIDs { merged[removedID] = nil }
            store.replaceChronicles(pulled.snapshot, journal: merged.values.sorted { $0.day < $1.day })
            // Memories, letters and summaries: the same on every device
            await cloud.synced(remote: pulled.smithRecords, topics: pulled.smithTopicIDs, legacyChanges: pulled.legacyChanges, legacyLeft: pulled.legacyLeft)
            lastSync = Date()
            lastError = nil
            rekeying = false
            failedRefreshes = 0
        } catch ChroniclesError.rekeying(let message) {
            // Chronicles is moving to a new key: keep what Smith has, try again in a while.
            // When it's done, the key in memory won't open the journal (caught below)
            rekeying = true
            lastError = message
        } catch ChroniclesError.keyChanged {
            // A re-key finished: the old key in memory (and any quick-unlock copy) is useless now
            rekeying = false
            Self.forgetQuickUnlock()
            lock()
            lastError = ChroniclesError.keyChanged.errorDescription
        } catch ChroniclesError.locked {
            // The session ended (revoked in Chronicles, idle, or the app switched off there)
            lastError = "Chronicles ended this session. Unlock again."
            Self.forgetQuickUnlock()
            lock()
        } catch {
            guard current else { return }
            lastError = error.localizedDescription
            failedRefreshes += 1
        }
    }

    static let stuckAfter: TimeInterval = 90
    @ObservationIgnored private var syncGeneration = 0
    @ObservationIgnored private var syncStarted = Date.distantPast

    /// For the menu: when Smith last synced, or that the last try failed.
    var syncStatus: String {
        if syncing { return "Syncing…" }
        if let failure = lastError { return "Last sync failed: \(failure)" }
        guard let last = lastSync else { return "Not synced yet" }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = Calendar.current.isDateInToday(last) ? "h:mm a" : "EEE d MMM, h:mm a"
        return "Synced \(formatter.string(from: last))"
    }

    /// Failed syncs in a row: each makes the loop wait longer before it tries again.
    @ObservationIgnored private var failedRefreshes = 0
    @ObservationIgnored private var lastAttempt = Date.distantPast

    /// Their journal, searched on this device (nil while locked: nothing is held).
    func searchJournal(_ query: JournalQuery) async -> (hits: [JournalHit], total: Int)? {
        guard let sync, state == .unlocked else { return nil }
        return await sync.searchJournal(query, neverMention: store.settings.neverMentionTopics)
    }

    // MARK: actions

    /// `chips`: show an Undo pill in the chat for each change (not for the Today page's checkboxes).
    func actionContext(estimate: @escaping @Sendable (String, String?, String?) async -> [String: Double]?, chips: Bool = true) -> ChroniclesActionContext {
        let sync = self.sync
        let store = self.store
        var context = ChroniclesActionContext(
            // Asked afresh each time: after a lock there is no writer, even for a reply already under way
            writer: { [weak self] in
                await MainActor.run {
                    guard let self, self.sync === sync else { return nil }
                    return self.liveWriter
                }
            },
            snapshot: { await MainActor.run { store.snapshot } },
            topicID: { names in await sync?.topicID(named: names) },
            // Read when asked, like the snapshot: a topic kept from AI since the reply began counts
            hiddenTopicIDs: { [weak self] in await MainActor.run { self?.hiddenTopicIDs ?? [] } },
            estimateNutrients: estimate,
            didWrite: { [weak self] result in
                await self?.wrote(result, chips: chips, from: sync)
            })
        context.mealLogs = mealLogs
        context.privateBillIDs = { await MainActor.run { store.settings.privateBills } }
        context.hiddenFeatures = { [weak self] in await MainActor.run { self?.hiddenFeatures ?? [] } }
        context.doseLinkEntryID = { key in await sync?.doseLinkEntryID(key) }
        context.visibleEntries = { await sync?.visibleEntries() ?? [] }
        context.topicNames = { await sync?.topicNameList() ?? [:] }
        context.medication = { medicationID in await sync?.medication(medicationID) }
        context.hasDoseLink = { key in await sync?.hasDoseLink(key) ?? false }
        context.wellnessEntryID = { [weak self] day in
            if let entryID = await sync?.wellnessEntryID(day: day) { return entryID }
            return await MainActor.run { self?.newWellness[day] }
        }
        context.noteWellnessEntry = { [weak self] day, entryID in await MainActor.run { self?.newWellness[day] = entryID } }
        context.taggedEntries = { await MainActor.run { store.taggedEntries } }
        context.takenTopicIDs = { await sync?.knownTopicIDs() ?? [] }
        context.recentChanges = { [weak self] in
            await MainActor.run {
                self?.liveRecentChanges().reversed().map { ($0.id, $0.summary) } ?? []
            }
        }
        context.undoChange = { [weak self] changeID in
            await self?.undoRecent(changeID) ?? "Smith is locked; unlock first."
        }
        return context
    }

    /// A tool changed something in Chronicles: its Undo pill, and Smith's picture of the
    /// day brought up to date before the tool answers, so the next tool in the same
    /// reply reads what this one wrote.
    private func wrote(_ result: WriteResult, chips: Bool, from sync: ChroniclesLiveSync?) async {
        guard isUnlocked, self.sync === sync else { return }
        if chips, let undo = result.undo {
            dropExpiredUndos()
            let item = Undoable(summary: result.summary, action: undo, expires: Date().addingTimeInterval(result.keepFor ?? 115))
            undoables.append(item)
        }
        await refresh()
    }

    // MARK: the Today page's checkboxes

    /// Ticks a task done, or back to to-do. False when it couldn't be saved.
    func setTask(_ taskID: String, done: Bool) async -> Bool {
        guard let writer = liveWriter, let taskNumber = Int(taskID) else { return false }
        return await save { try await writer.setTaskStatus(id: taskNumber, status: done ? "done" : "todo") }
    }

    /// Ticks a priority off or back on: found in the fresh read by its id (else its
    /// words), so a list reordered in Chronicles since can't tick a different one.
    func setPriority(_ item: PriorityList.Item, done: Bool) async -> Bool {
        await changePriorities { items in
            guard let itemIndex = items.firstIndex(where: { $0.same(item) }) else { return nil }
            var list = items; list[itemIndex].done = done; return list
        }
    }

    /// Takes a priority off today's list (found by its id, else its words).
    func removePriority(_ item: PriorityList.Item) async -> Bool {
        await changePriorities { items in
            guard items.contains(where: { $0.same(item) }) else { return nil }
            return items.filter { !$0.same(item) }
        }
    }

    /// Takes a win off today's list.
    func removeWin(_ winID: String) async -> Bool {
        guard let writer = liveWriter, let entry = store.snapshot?.wins.flatMap({ Int($0.entryID) }) else { return false }
        return await save {
            let changed = try await writer.updateWins(entryID: entry) { items in
                items.contains(where: { $0.id == winID }) ? items.filter { $0.id != winID } : nil
            }
            if !changed { throw ChroniclesError.notFound("That win isn’t on the list any more.") }
        }
    }

    /// Takes an item off one shopping list.
    func removeShoppingItem(_ itemID: String, fromList listID: String) async -> Bool {
        guard let writer = liveWriter, let entry = Int(listID) else { return false }
        return await save {
            let changed = try await writer.updateShopping(entryID: entry) { items in
                items.contains(where: { $0.id == itemID }) ? items.filter { $0.id != itemID } : nil
            }
            if !changed { throw ChroniclesError.notFound("That item isn’t on the list any more.") }
        }
    }

    /// Adds a priority at the end of the list (a new list when there isn't one).
    func addPriority(_ text: String) async -> Bool {
        let words = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty, let writer = liveWriter else { return false }
        guard let entry = store.snapshot?.priorities?.entryID.flatMap(Int.init) else {
            guard let topic = await sync?.topicID(named: ["Priorities"]) else {
                lastError = "There's no Priorities topic in Chronicles yet."; return false
            }
            return await save {
                let shape = ChroniclesShapes.newPriorities([.init(text: words, done: false, id: UUID().uuidString.lowercased())],
                                                           day: Day.key(), topicID: topic)
                _ = try await writer.createEntry(content: shape.content, metadata: shape.metadata)
            }
        }
        let item = PriorityList.Item(text: words, done: false, id: UUID().uuidString.lowercased())
        return await save { try await writer.updatePriorities(entryID: entry) { $0 + [item] } }
    }

    // MARK: adding from Home

    /// A new task for today (or a day), made by them. Returns nil when it was added, else why not.
    func addTask(title: String, day: String? = nil, time: String? = nil) async -> String? {
        let tool = AddTaskTool(actionContext(estimate: { _, _, _ in nil }, chips: false))
        var input: [String: JSONValue] = ["title": .string(title), "explicit": true, "date": .string(day ?? Day.key())]
        if let time { input["time"] = .string(time) }
        do {
            let result = try await tool.run(.object(input))
            return result.hasPrefix("Added") ? nil : result
        } catch { return error.localizedDescription }
    }

    /// Adds a priority to the end of today's list (making the list if there isn't one).
    /// Returns nil when saved, else why not.
    func addPriority(_ text: String) async -> String? {
        let tool = EditPrioritiesTool(actionContext(estimate: { _, _, _ in nil }, chips: false))
        do {
            let result = try await tool.run(["action": "add", "text": .string(text), "explicit": true])
            return result.hasPrefix("Added") ? nil : result
        } catch { return error.localizedDescription }
    }

    /// Changes a task as asked on its sheet (fields in edit_task's words; "none" clears one).
    /// Returns nil when saved, else why not.
    func editTask(_ taskID: String, fields: [String: JSONValue]) async -> String? {
        let tool = EditTaskTool(actionContext(estimate: { _, _, _ in nil }, chips: false))
        var input = fields
        input["task_id"] = .string(taskID); input["explicit"] = true
        do {
            let result = try await tool.run(.object(input))
            return result.hasPrefix("Changed") ? nil : result
        } catch { return error.localizedDescription }
    }

    /// Sets parts of today's wellness check-in (mood, sleep hours, how rested, water). Returns nil when saved, else why not.
    func updateWellness(_ fields: [String: JSONValue]) async -> String? {
        let tool = UpdateWellnessTool(actionContext(estimate: { _, _, _ in nil }, chips: false), userMessage: "", isTapOnScreen: true)
        do {
            let result = try await tool.run(.object(fields))
            return result.hasPrefix("Updated") ? nil : result
        } catch { return error.localizedDescription }
    }

    // MARK: the entry editor

    /// The topics an entry can be written in, by name.
    func entryTopics() async -> [(id: Int, name: String)] {
        let names = await sync?.topicNameList() ?? [:]
        return names.map { (id: $0.key, name: $0.value) }
            // Smith's own topics (AI Memory) are written by Smith, not from the quick entry
            .filter { SmithTopics.which($0.name) == nil }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Bill and Spending can be added: Budget & bills isn't kept from AI.
    var financeShared: Bool { isUnlocked && !hiddenFeatures.contains("bills") }

    /// Budget & bills' categories (none when it can't be read).
    func budgetCategories() async -> [QuickFinance.Category] {
        guard financeShared, let writer = liveWriter else { return [] }
        return (try? await writer.budgetCategories()) ?? []
    }

    /// A new bill or spending line from the quick entry. False when it couldn't be saved.
    func saveFinance(_ finance: QuickFinance, record: JSONValue) async -> Bool {
        guard financeShared, let writer = liveWriter else { return false }
        return await save { _ = try await writer.addFinanceRecord(finance, record: record) }
    }

    /// Every entry Smith holds (only what Chronicles lets it see), with the topics' names: the Journal tab's.
    func journal() async -> (entries: [LiveEntry], topics: [Int: String]) {
        guard isUnlocked, let sync else { return ([], [:]) }
        return (await sync.visibleEntries(), await sync.topicNameList())
    }

    /// An entry edited in the quick entry's form: read fresh, the form's text and fields put over
    /// it (everything the form doesn't show kept), saved. False when it couldn't be saved.
    func saveEdit(entryID: Int, input: EntryInput, fields: [TopicField]) async -> Bool {
        guard let writer = liveWriter else { return false }
        return await save { try await writer.editEntry(id: entryID, input: input, fields: fields) }
    }

    /// A new topic in Chronicles, by name. Nil when it was made, else why not (Chronicles lets the
    /// AI app make a few a day).
    func createTopic(named name: String) async -> String? {
        let words = name.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return "Give the topic a name." }
        guard let writer = liveWriter else { return "Unlock Smith first." }
        if let existing = await sync?.topicNameList().values, existing.contains(where: { $0.lowercased() == words.lowercased() }) {
            return "There's already a topic called \(words)."
        }
        let taken = await sync?.knownTopicIDs() ?? []
        return await save { _ = try await writer.createTopic(named: String(words.prefix(80)), taken: taken) } ? nil : (lastError ?? "That topic wasn't made.")
    }

    /// Stars an entry, or takes its star off (Chronicles' favourite).
    func setEntryFavorite(_ entryID: Int, _ isFavorite: Bool) async -> Bool {
        guard let writer = liveWriter else { return false }
        return await save { try await writer.setEntryFavorite(id: entryID, isFavorite) }
    }

    /// Deletes an entry. Chronicles keeps a copy in its list of the AI app's changes, to put back.
    func deleteEntry(_ entryID: Int) async -> Bool {
        guard let writer = liveWriter else { return false }
        return await save { _ = try await writer.deleteEntry(id: entryID) }
    }

    /// A new entry, written by them, as the quick entry composed it. False when it couldn't be saved.
    func saveEntry(_ composed: EntryComposer.Composed) async -> Bool {
        guard let writer = liveWriter else { return false }
        return await save { _ = try await writer.createEntry(content: composed.content, metadata: composed.metadata) }
    }

    /// A scheduled dose ticked taken (with its Meals row, as Chronicles adds one), or back to not taken.
    func setDose(medicationID: String, time: String, taken: Bool) async -> Bool {
        guard let writer = liveWriter, let medicationNumber = Int(medicationID) else { return false }
        let today = Day.key()
        if taken {
            // What "Smith, I took it" does, but by the medication's id: a name could match
            // another medication, or need a "which one?"
            let tool = LogDoseTool(actionContext(estimate: { _, _, _ in nil }, chips: false))
            return await save { try await tool.markTaken(medicationID: medicationID, time: time) }
        }
        let link = MedNutrients.linkKey(medicationID: medicationNumber, date: today, time: time)
        let meal = await sync?.doseLinkEntryID(link)
        return await save {
            _ = try await writer.logDose(medicationID: medicationNumber, scheduledTime: time, date: today, status: "pending", takenAt: nil)
            // The Meals row the tick added goes too (if Chronicles lets the app remove it)
            if let meal { _ = try? await writer.deleteEntry(id: meal) }
        }
    }

    /// One more check-in on a habit today, or one fewer.
    func setHabit(_ habitID: String, add: Bool) async -> Bool {
        guard let writer = liveWriter, let habitNumber = Int(habitID) else { return false }
        let today = Day.key()
        return await save {
            if add { _ = try await writer.checkHabit(habitID: habitNumber, day: today) } else { try await writer.undo(.uncheckHabit(habitID: habitNumber, day: today)) }
        }
    }

    /// A routine session ticked done (an Exercise entry, as Chronicles logs it), or unticked (that entry removed).
    func setExercise(_ slot: DayOverview.ExerciseSlot, done: Bool) async -> Bool {
        guard let writer = liveWriter else { return false }
        if !done {
            guard let sessionID = slot.sessionID.flatMap(Int.init) else { return true }
            return await save {
                // Only a bare session for this slot goes: one they've written notes or
                // details on (perhaps logged in Chronicles itself) stays
                let entry = try await writer.readEntry(id: sessionID)
                guard entry.metadata["_aiHidden"]?.bool != true, entry.metadata["_routineLink"]?.string == slot.key else {
                    throw ChroniclesError.notFound("That session can’t be removed from here. You can remove it in Chronicles.")
                }
                let customFields = entry.metadata["_customFields"]
                let theirs = ["notes", "distance", "calories"].contains { field in
                    !(customFields?[field]?.string ?? customFields?[field]?.double.map { String($0) } ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                guard !theirs else {
                    throw ChroniclesError.notFound("That session has your notes on it, so Smith left it. You can remove it in Chronicles.")
                }
                _ = try await writer.deleteEntry(id: sessionID)
            }
        }
        guard let topic = await sync?.topicID(named: ["Exercise"]) else {
            lastError = "There's no Exercise topic in Chronicles yet."; return false
        }
        guard !hiddenTopicIDs.contains(topic) else {
            lastError = "Exercise is kept from AI in Chronicles, so Smith can't log it."; return false
        }
        return await save { _ = try await writer.logRoutineSession(slot.routine, day: Day.key(), time: slot.time, exerciseTopicID: topic) }
    }

    /// Adds a win (a new Wins entry for today when there isn't one).
    func addWin(_ text: String) async -> Bool {
        let words = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty, let writer = liveWriter else { return false }
        let item = WinsList.Item(text: words)
        guard let entry = store.snapshot?.wins.flatMap({ Int($0.entryID) }) else {
            guard let topic = await sync?.topicID(named: ["Wins"]) else {
                lastError = "There's no Wins topic in Chronicles yet."; return false
            }
            return await save {
                let shape = ChroniclesShapes.newWins([item], day: Day.key(), topicID: topic)
                _ = try await writer.createEntry(content: shape.content, metadata: shape.metadata)
            }
        }
        return await save { try await writer.updateWins(entryID: entry) { $0 + [item] } }
    }

    /// Ticks an item on one shopping list got, or back to still to get, by its id.
    func setShoppingItem(_ itemID: String, onList listID: String, got: Bool) async -> Bool {
        guard let writer = liveWriter, let entry = Int(listID) else { return false }
        return await save {
            let changed = try await writer.updateShopping(entryID: entry) { items in
                guard let itemIndex = items.firstIndex(where: { $0.id == itemID }) else { return nil }
                var list = items; list[itemIndex].checked = got; return list
            }
            if !changed { throw ChroniclesError.notFound("That item isn’t on the list any more.") }
        }
    }

    /// Adds an item to one shopping list (category "other", as Chronicles' quick add does).
    func addShoppingItem(_ name: String, toList listID: String) async -> Bool {
        let words = name.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty, let writer = liveWriter, let entry = Int(listID) else { return false }
        let item = ShoppingList.Item(name: words)
        return await save { try await writer.updateShopping(entryID: entry) { $0 + [item] } }
    }

    private func changePriorities(_ change: @escaping @Sendable ([PriorityList.Item]) -> [PriorityList.Item]?) async -> Bool {
        guard let writer = liveWriter, let entry = store.snapshot?.priorities?.entryID.flatMap(Int.init) else { return false }
        return await save {
            if !(try await writer.updatePriorities(entryID: entry, change)) {
                throw ChroniclesError.notFound("That priority isn’t on the list any more.")
            }
        }
    }

    /// Saves, then brings Smith's picture of the day up to date.
    private func save(_ write: () async throws -> Void) async -> Bool {
        do {
            try await write()
            await refresh()
            return true
        } catch ChroniclesError.keyChanged {
            Self.forgetQuickUnlock(); lock(); lastError = ChroniclesError.keyChanged.errorDescription
        } catch {
            lastError = "That didn’t save: \(error.localizedDescription)"
        }
        return false
    }

    func undo(_ item: Undoable) async -> String? {
        let error = await perform(item)?.shown
        if isLocked, let error { lastError = error }
        return error
    }

    /// Undoes one change; nil when it worked, else what went wrong: in words for the
    /// screen, and for the model without the server's own text (ChroniclesError.forModel).
    private func perform(_ item: Undoable) async -> (shown: String, forModel: String)? {
        func forget() {
            undoables.removeAll { $0.id == item.id }
        }
        guard let session, let client, item.expires > Date(), undoables.contains(where: { $0.id == item.id }) else {
            forget()
            let message = "That can’t be undone any more. You can change it in Chronicles."
            return (message, message)
        }
        guard !undoing.contains(item.id) else {
            let message = "That change is already being undone."
            return (message, message)
        }
        undoing.insert(item.id)
        defer { undoing.remove(item.id) }
        let mealLogs = self.mealLogs
        do {
            try await ChroniclesWriter(client: client, session: session).undo(item.action)
            if case .deleteEntry(let deletedEntryID) = item.action { await mealLogs.forget(entryID: deletedEntryID) }
            // Forgotten only once it worked: a failed undo can be tried again
            forget()
            await refresh()
            return nil
        } catch ChroniclesError.keyChanged {
            Self.forgetQuickUnlock(); lock()
            return (ChroniclesError.keyChanged.errorDescription ?? "", ChroniclesError.keyChanged.forModel)
        } catch let incomplete as UndoIncomplete {
            // Some of it was put back: the screen shows things as they now are, and the
            // change stays in the list so the rest can be tried again
            await refresh()
            return (incomplete.localizedDescription, incomplete.forModel)
        } catch let chroniclesError as ChroniclesError {
            return ("Undo didn’t work: \(chroniclesError.localizedDescription)", "Undo didn't work: \(chroniclesError.forModel)")
        } catch {
            return ("Undo didn’t work: \(error.localizedDescription)", "Undo didn't work; it can be changed in Chronicles.")
        }
    }

    private(set) var undoing: Set<UUID> = []

    private func liveRecentChanges() -> [Undoable] {
        dropExpiredUndos()
        return undoables
    }

    private func undoRecent(_ changeID: UUID) async -> String {
        guard let item = liveRecentChanges().first(where: { $0.id == changeID }) else {
            return "That change can't be undone here any more. It can be changed in Chronicles."
        }
        if let problem = await perform(item) { return problem.forModel }
        return "Undid: \(item.summary)"
    }

    func dropExpiredUndos(now: Date = Date()) {
        undoables.removeAll { $0.expires <= now }
    }
}
