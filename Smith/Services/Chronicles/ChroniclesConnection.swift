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
        /// What undoing it does (after a partial undo, only the parts still to put back).
        var action: UndoAction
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
    @ObservationIgnored let cloud: SmithCloud

    init(store: SmithStore) {
        self.store = store
        state = store.settings.chroniclesEmail == nil ? .notSetUp : .locked
        cloud = SmithCloud(store: store)
        // Connected once everything here is set up: the cloud asks this connection for its writer
        cloud.connect(writer: { [unowned self] in self.liveWriter },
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
    /// Apple Health day records made this session, by day (so a day is never made twice).
    @ObservationIgnored private var newAppleHealthDays: [String: Int] = [:]
    /// A repair of the wellness cards is under way (`repairWellnessCards`).
    @ObservationIgnored private var repairingWellnessCards = false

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
        newWellness = [:]; newAppleHealthDays = [:]; repairingWellnessCards = false; failedRefreshes = 0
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

    /// Forget the account on this device (back to Export All imports). Ends the session
    /// once (`signOut` forgets the quick-unlock copy, so `lock` signs out on the server).
    func disconnect() {
        signOut()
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

    /// How often the loop asks Chronicles "anything new?" (one light request).
    private static let changeCheckInterval: Duration = .seconds(20)
    /// A full sync at least this often: doses, bills and settings aren't in the change feed.
    private static let fullSyncInterval: TimeInterval = 5 * 60
    /// While Chronicles moves to a new key: tried again this often.
    private static let rekeyingRetryInterval: TimeInterval = 2 * 60
    /// After failed syncs in a row, the wait before the next try: this, doubled per failure…
    private static let retryBackoffBase: TimeInterval = 30
    /// …doubled at most this many times…
    private static let retryBackoffMaxDoublings = 6
    /// …and never longer than this.
    private static let retryBackoffLongest: TimeInterval = 10 * 60

    /// The wait after `failures` failed syncs in a row: 1 minute, then 2, 4, up to 10.
    static func retryWait(afterFailures failures: Int) -> TimeInterval {
        min(retryBackoffLongest, retryBackoffBase * pow(2, Double(min(failures, retryBackoffMaxDoublings))))
    }

    private func startRefreshLoop() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            // Changes made in Chronicles (or on the other device) arrive on their own:
            // one light "anything new?" request now and then, and a sync only when there is.
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.changeCheckInterval)
                guard let self, !Task.isCancelled else { return }
                await self.loopTick()
            }
        }
    }

    /// One turn of the refresh loop: auto-lock, then a sync if one is due or Chronicles has changes.
    private func loopTick() async {
        checkAutoLock()
        guard state == .unlocked, !syncing, let sync else { return }
        if failedRefreshes > 0, Date().timeIntervalSince(lastAttempt) < Self.retryWait(afterFailures: failedRefreshes) { return }
        let every = rekeying ? Self.rekeyingRetryInterval : Self.fullSyncInterval
        var due = Date().timeIntervalSince(lastSync ?? .distantPast) > every
        if !due && !rekeying {
            do { due = try await sync.checkForChanges() } catch {
                // The session ended, or the key changed: the refresh finds out which, and locks
                due = true
            }
        }
        if due { await refresh() }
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

    /// While waiting for a sync under way: how often to look…
    private static let syncWaitInterval: Duration = .milliseconds(100)
    /// …and for how many looks at most (20 seconds).
    private static let syncWaitLooks = 200

    /// Waits (up to 20 seconds) for a sync already under way, unless it is taken to be stuck.
    private func waitForSyncInFlight() async {
        var looks = 0
        while syncing && looks < Self.syncWaitLooks && Date().timeIntervalSince(syncStarted) < Self.stuckAfter {
            try? await Task.sleep(for: Self.syncWaitInterval); looks += 1
        }
    }

    /// Before a tool reads: Smith's copy brought up to date. A sync already under way is waited
    /// for; otherwise one is made unless the last was moments ago.
    func refreshIfStale(olderThan seconds: TimeInterval = 5) async {
        guard state == .unlocked, sync != nil else { return }
        await waitForSyncInFlight()
        if let last = lastSync, Date().timeIntervalSince(last) < seconds { return }
        await refresh()
    }

    /// After a write: a sync already under way may have read Chronicles before the write
    /// landed, so it is waited for and a new one made; one that began meanwhile (and so sees
    /// the write) is waited for too. The next tool then reads what was written.
    private func refreshAfterWrite() async {
        await waitForSyncInFlight()
        await refresh()
        await waitForSyncInFlight()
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
        // …and for the session it began in. Locked (or signed in afresh) while it was under way:
        // nothing from it is kept, and nothing it hit may lock the newer session
        var stillWanted: Bool { current && self.sync === sync }
        defer {
            if current, refreshAgain { refreshAgain = false; Task { await self.refresh() } }
        }
        syncing = true
        syncStarted = Date()
        lastAttempt = Date()
        defer { if current { syncing = false } }
        do {
            let pulled = try await sync.refresh()
            // Otherwise the account's Anthropic key would be put back in memory after the lock
            guard stillWanted, state == .unlocked else { return }
            keepSettings(from: pulled)
            let journal = await summarizedJournal(pulled)
            // Locked, or another account signed in, while the summaries were made: nothing
            // of this account's is put back in memory (or saved under the other's key)
            guard stillWanted, state == .unlocked else { return }
            store.replaceChronicles(pulled.snapshot, journal: journal)
            // Memories, letters and summaries: the same on every device
            await cloud.synced(remote: pulled.smithRecords, topics: pulled.smithTopicIDs, legacyChanges: pulled.legacyChanges, legacyLeft: pulled.legacyLeft)
            unreadableEntryCount = pulled.unreadableEntryIDs.count
            lastSync = Date()
            lastError = nil
            rekeying = false
            failedRefreshes = 0
            // Wellness cards an earlier Smith wrote on or made, put right (after each sync, with everything read)
            if !repairingWellnessCards { Task { await self.repairWellnessCards() } }
        } catch is ChroniclesRefreshSuperseded {
            // A newer refresh of the same sync has it in hand
        } catch ChroniclesError.rekeying(let message) {
            guard stillWanted else { return }
            // Chronicles is moving to a new key: keep what Smith has, try again in a while.
            // When it's done, the key in memory won't open the journal (caught below)
            rekeying = true
            lastError = message
        } catch ChroniclesError.keyChanged {
            guard stillWanted else { return }
            // A re-key finished: the old key in memory (and any quick-unlock copy) is useless now
            rekeying = false
            Self.forgetQuickUnlock()
            lock()
            lastError = ChroniclesError.keyChanged.errorDescription
        } catch ChroniclesError.locked {
            guard stillWanted else { return }
            // The session ended (revoked in Chronicles, idle, or the app switched off there)
            lastError = "Chronicles ended this session. Unlock again."
            Self.forgetQuickUnlock()
            lock()
        } catch {
            guard stillWanted else { return }
            lastError = error.localizedDescription
            failedRefreshes += 1
        }
    }

    /// The account's settings from a sync: what is kept from AI, the AI chosen, the home city,
    /// the wallpaper and the accent.
    private func keepSettings(from pulled: ChroniclesLiveSync.Result) {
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
    }

    /// The journal's records after a sync: new and changed entries summarized here, removed ones gone.
    private func summarizedJournal(_ pulled: ChroniclesLiveSync.Result) async -> [JournalRecord] {
        let existing = Dictionary(store.journal.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // ("Never mention" topics are chosen in Chronicles now: what it keeps from AI never arrives)
        let updated = await JournalVaultBuilder.records(for: pulled.journal, existing: existing, neverMention: [],
                                                        summarizer: OnDeviceJournalSummarizer())
        var merged = pulled.isFullLoad ? [:] : existing
        for record in updated { merged[record.id] = record }
        for removedID in pulled.removedJournalIDs { merged[removedID] = nil }
        return merged.values.sorted { $0.day < $1.day }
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
    /// Entries the last sync couldn't open (too few to mean a new key): skipped, not shown.
    private(set) var unreadableEntryCount = 0
    @ObservationIgnored private var lastAttempt = Date.distantPast

    /// Their journal, searched on this device (nil while locked: nothing is held).
    func searchJournal(_ query: JournalQuery) async -> (hits: [JournalHit], total: Int)? {
        guard let sync, state == .unlocked else { return nil }
        return await sync.searchJournal(query)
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
            let item = Undoable(summary: result.summary, action: undo, expires: Date().addingTimeInterval(result.keepFor ?? WriteResult.defaultUndoWindow))
            undoables.append(item)
        }
        await refreshAfterWrite()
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

    /// Text from a one-line field: its lines joined, spaces trimmed.
    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Adds a priority at the end of the list (a new list when there isn't one). False when
    /// it wasn't saved, with why in `lastError`. The one way in is edit_priorities (below), so
    /// a Priorities topic kept from AI is never written to from Smith.
    func addPriority(_ text: String) async -> Bool {
        let problem: String? = await addPriority(text)
        if let problem { lastError = problem }
        return problem == nil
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
        let words = Self.oneLine(text)
        guard !words.isEmpty else { return "What should the priority say?" }
        let tool = EditPrioritiesTool(actionContext(estimate: { _, _, _ in nil }, chips: false))
        do {
            let result = try await tool.run(["action": "add", "text": .string(words), "explicit": true])
            return result.hasPrefix("Added") ? nil : result
        } catch { return error.localizedDescription }
    }

    /// Starts a fresh priorities list (a new Priorities entry; the old one stays). Returns nil
    /// when saved, else why not. Through edit_priorities, so a topic kept from AI is never written.
    func newPrioritiesList() async -> String? {
        let tool = EditPrioritiesTool(actionContext(estimate: { _, _, _ in nil }, chips: false))
        do {
            let result = try await tool.run(["action": "new_list", "explicit": true])
            return result.hasPrefix("Started") ? nil : result
        } catch { return error.localizedDescription }
    }

    /// Starts a fresh, empty wins list (a new Wins entry; the old one stays). Returns nil when
    /// saved, else why not.
    func newWinsList() async -> String? {
        await startWinsList(with: []) ? nil : (lastError ?? "That didn’t save.")
    }

    /// A new Wins entry for today holding `items`, never in a Wins topic kept from AI (Smith
    /// couldn't see it afterwards, and every later win would start another one).
    private func startWinsList(with items: [WinsList.Item]) async -> Bool {
        guard let writer = liveWriter else { lastError = "Chronicles is locked."; return false }
        guard let topic = await sync?.topicID(named: ["Wins"]) else {
            lastError = "There's no Wins topic in Chronicles yet."; return false
        }
        guard !hiddenTopicIDs.contains(topic) else {
            lastError = "Wins are kept from AI in Chronicles, so Smith can't start a list. You can start one in Chronicles."; return false
        }
        let today = Day.key()
        return await WriteQueue.shared.run(WriteQueue.winsKey(day: today)) {
            await save {
                let shape = ChroniclesShapes.newWins(items, day: today, topicID: topic)
                _ = try await writer.createEntry(content: shape.content, metadata: shape.metadata)
            }
        }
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

    /// Today's wellness check-in from the quick entry: what was filled in goes into today's card. Smith
    /// never makes one: with no card started in Chronicles today, nothing is saved and `lastError` says so.
    func saveWellnessCheckIn(_ fields: [String: JSONValue]) async -> Bool {
        guard let writer = liveWriter else { lastError = "Unlock Smith first."; return false }
        let today = Day.key()
        var set = fields.filter { field in !field.key.hasPrefix("_") && field.key != "date" }
        // A day with a flow logged is a period day
        if let flow = set["flowIntensity"]?.string { set["periodToday"] = .bool(!flow.isEmpty) }
        guard !set.isEmpty else { return false }
        let topic = await sync?.topicID(named: ["Wellness"])
        if let topic, hiddenTopicIDs.contains(topic) {
            lastError = "Wellness is kept from AI in Chronicles, so Smith can't save a check-in. You can add it in Chronicles."; return false
        }
        guard let entryID = await sync?.wellnessEntryID(day: today) else {
            lastError = ChroniclesWriter.NoWellnessCard(day: today).errorDescription; return false
        }
        return await save { _ = try await writer.saveWellness(entryID: entryID, day: today, set: set, addWater: 0, topicID: topic) }
    }

    /// A chat's transcript, word for word, in Chronicles' Saved Chats topic, saved the way Chronicles'
    /// own "/save chat" saves one (a saved-chat entry; the topic made the first time). One entry per
    /// conversation: with `replacing`, that entry is brought up to date (made afresh if it has gone).
    /// Saved there even when the topic is kept from AI: that keeps it from being read, and this is
    /// only written. Returns the entry's id, or nil when it wasn't saved (locked, or out of reach).
    func saveChatTranscript(_ transcript: String, replacing entryID: Int? = nil) async -> Int? {
        let words = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, let writer = liveWriter, let sync else { return nil }
        let content = ChroniclesShapes.html(words)
        if let entryID {
            let updated = await save { try await writer.updateSavedChat(id: entryID, content: content) }
            if updated { return entryID }
            // Gone (deleted in Chronicles) or out of reach: a new one below, or nil
            guard isUnlocked else { return nil }
        }
        // The topics known first (just unlocked, before the first refresh): never a second Saved Chats
        if lastSync == nil { await refresh() }
        guard self.sync === sync, !(await sync.topicNameList()).isEmpty else { return nil }
        let topicName = SmithTopics.savedChats
        if await sync.topicID(named: [topicName]) == nil, let problem = await createTopic(named: topicName),
           await sync.topicID(named: [topicName]) == nil {
            lastError = problem; return nil
        }
        guard let topic = await sync.topicID(named: [topicName]) else { return nil }
        var made: Int?
        let saved = await save {
            made = try await writer.createEntry(content: content, metadata: ["_taxonomyId": .number(Double(topic)), "_widgetType": "saved-chat"])
        }
        return saved ? made : nil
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

    /// Bill and Spending can be added from the quick entry: unlocked. (Whether or not Budget &
    /// bills is kept from AI: that keeps it from the companion, which never sees what's added here.)
    var financeShared: Bool { isUnlocked }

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
        let words = Self.oneLine(name)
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
        guard !hiddenFeatures.contains("habits") else {
            lastError = "Habits are kept from AI in Chronicles, so they can only be checked off there."; return false
        }
        let today = Day.key()
        // Check-ins seen before: a log that doesn't come back now is not a reason to start a new one
        let logExpected = store.snapshot?.habits.contains { habit in !habit.log.isEmpty } ?? false
        return await save {
            if add {
                _ = try await writer.checkHabit(habitID: habitNumber, day: today, logExpected: logExpected)
            } else {
                try await writer.uncheckHabit(habitID: habitNumber, day: today)
            }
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

    /// Adds a win (a new Wins entry for today when there isn't one). A tap of theirs, so it may
    /// write; but a new list is never made in a Wins topic kept from AI: Smith couldn't see it
    /// afterwards, and every later win would start another one.
    func addWin(_ text: String, newList: Bool = false) async -> Bool {
        let words = Self.oneLine(text)
        guard !words.isEmpty, let writer = liveWriter else { return false }
        let item = WinsList.Item(text: words)
        if newList { return await startWinsList(with: [item]) }
        if let entry = store.snapshot?.wins.flatMap({ Int($0.entryID) }) {
            return await save { try await writer.updateWins(entryID: entry) { $0 + [item] } }
        }
        guard let topic = await sync?.topicID(named: ["Wins"]) else {
            lastError = "There's no Wins topic in Chronicles yet."; return false
        }
        guard !hiddenTopicIDs.contains(topic) else {
            lastError = "Wins are kept from AI in Chronicles, so Smith can't start a list. You can add it in Chronicles."; return false
        }
        let today = Day.key()
        // One new list at a time: a second win added meanwhile goes on the list the first one made
        return await WriteQueue.shared.run(WriteQueue.winsKey(day: today)) {
            if let madeMeanwhile = store.snapshot?.wins.flatMap({ Int($0.entryID) }) {
                return await save { try await writer.updateWins(entryID: madeMeanwhile) { $0 + [item] } }
            }
            return await save {
                let shape = ChroniclesShapes.newWins([item], day: today, topicID: topic)
                _ = try await writer.createEntry(content: shape.content, metadata: shape.metadata)
            }
        }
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
    /// (A tap of theirs on a list Smith can see, so it is shared with AI: no privacy check needed.)
    func addShoppingItem(_ name: String, toList listID: String) async -> Bool {
        let words = Self.oneLine(name)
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
            await refreshAfterWrite()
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
        // The change as it is held now (after a partial undo, only what is still to put back)
        guard let session, let client, item.expires > Date(), let action = undoables.first(where: { $0.id == item.id })?.action else {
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
            try await ChroniclesWriter(client: client, session: session).undo(action)
            if case .deleteEntry(let deletedEntryID) = action { await mealLogs.forget(entryID: deletedEntryID) }
            // Forgotten only once it worked: a failed undo can be tried again
            forget()
            await refresh()
            return nil
        } catch ChroniclesError.keyChanged {
            Self.forgetQuickUnlock(); lock()
            return (ChroniclesError.keyChanged.errorDescription ?? "", ChroniclesError.keyChanged.forModel)
        } catch let incomplete as UndoIncomplete {
            // Some of it was put back: the screen shows things as they now are, and the
            // change stays in the list with only the rest, so trying again doesn't put
            // back twice what is already back
            if let itemIndex = undoables.firstIndex(where: { $0.id == item.id }) { undoables[itemIndex].action = .all(incomplete.failed) }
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

// MARK: Planning

/// What Planning changes in Chronicles: a goal, a milestone or a task (each an entry in its topic).
enum PlanEntryKind: Sendable {
    case goal, milestone, task

    /// The topic it lives in, by the names Chronicles gives it.
    var topicNames: [String] {
        switch self { case .goal: ["Goal", "Goals"]; case .milestone: ["Milestone", "Milestones"]; case .task: ["Task", "Tasks"] }
    }
    var word: String { switch self { case .goal: "goal"; case .milestone: "milestone"; case .task: "task" } }
    /// The field its name is kept in.
    var titleKey: String {
        switch self { case .goal: "goalObjective"; case .milestone: "milestoneObjective"; case .task: "taskDescription" }
    }
}

extension ChroniclesConnection {
    /// One goal, milestone or task read fresh from Chronicles: its fields (its notes are only
    /// here). nil when it can't be read.
    func planEntryFields(_ entryID: String) async -> [String: JSONValue]? {
        guard let writer = liveWriter, let entryNumber = Int(entryID) else { return nil }
        return try? await writer.readEntry(id: entryNumber).metadata["_customFields"]?.object ?? [:]
    }

    /// A new goal, milestone or task, in the shape `shape` makes for its topic. Returns nil when
    /// it was saved, else why not. Never in a topic kept from AI: Smith couldn't see it afterwards.
    func addPlanEntry(_ kind: PlanEntryKind, shape: (Int) -> (content: String, metadata: JSONValue)) async -> String? {
        guard let writer = liveWriter else { return "Unlock Smith first." }
        guard let topic = await sync?.topicID(named: kind.topicNames) else {
            return "There's no \(kind.word.capitalized) topic in Chronicles yet."
        }
        guard !hiddenTopicIDs.contains(topic) else {
            return "Your \(kind.word)s are kept from AI in Chronicles, so Smith can't add one. You can add it in Chronicles."
        }
        let made = shape(topic)
        return await save { _ = try await writer.createEntry(content: made.content, metadata: made.metadata) }
            ? nil : (lastError ?? "That didn’t save.")
    }

    /// A goal, milestone or task changed: only the fields given, in Chronicles' names, on a fresh
    /// read. A task's go through Chronicles' task editor rules (its deadline moves with its day, a
    /// time needs a day). Returns nil when saved, else why not.
    func editPlanEntry(_ entryID: String, kind: PlanEntryKind, fields: [String: JSONValue]) async -> String? {
        guard !fields.isEmpty else { return nil }
        guard let writer = liveWriter, let entryNumber = Int(entryID) else { return "Unlock Smith first." }
        let today = Day.key()
        let (isTask, titleKey) = (kind == .task, kind.titleKey)
        return await save {
            try await writer.editPlanEntry(id: entryNumber, fields: fields, isTask: isTask, titleKey: titleKey, today: today)
        } ? nil : (lastError ?? "That didn’t save.")
    }

    /// Deletes a goal, milestone or task. Chronicles keeps a copy to put back. Nil when it went.
    func deletePlanEntry(_ entryID: String) async -> String? {
        guard let entryNumber = Int(entryID) else { return "That isn't in Chronicles." }
        return await deleteEntry(entryNumber) ? nil : (lastError ?? "That wasn’t deleted.")
    }

    /// The vision and areas can be changed from here: unlocked, and the vision shared with AI.
    var visionShared: Bool { isUnlocked && !hiddenFeatures.contains("vision") }

    /// The vision and areas changed by `change`, on a fresh read of Chronicles' setting. Returns
    /// nil when saved (or there was nothing to change), else why not.
    func changeVision(_ change: @escaping @Sendable (JSONValue) -> JSONValue?) async -> String? {
        guard let writer = liveWriter else { return "Unlock Smith first." }
        guard !hiddenFeatures.contains("vision") else {
            return "Your vision is kept from AI in Chronicles, so it can only be changed there."
        }
        // Anything of theirs seen in the setting before: then it must come back to be changed
        let vision = store.snapshot?.vision
        let expected = vision.map { seen in
            seen.overall != nil || seen.areas.contains { $0.vision != nil || $0.photo != nil || $0.shown == true }
        } ?? false
        return await save { try await writer.updateGoalCategories(expected: expected, change) } ? nil : (lastError ?? "That didn’t save.")
    }
}

// MARK: Finance

extension ChroniclesConnection {
    /// Finance can be read and changed from here: unlocked. The Finance screen shows it even while
    /// Budget & bills is kept from AI (the owner's call): keeping it from AI keeps it from the
    /// companion — the sync leaves bills out of its snapshot (ChroniclesLive) — not from this screen.
    var financeShown: Bool { isUnlocked }

    /// Every finance record and the balance and income, opened, or why not.
    func financeBook() async -> Result<FinanceBook, FinanceProblem> {
        guard let writer = liveWriter else { return .failure(.locked) }
        do { return .success(try await writer.financeBook()) }
        catch ChroniclesError.keyChanged { Self.forgetQuickUnlock(); lock(); return .failure(.locked) }
        catch { return .failure(.other(error.localizedDescription)) }
    }

    /// A new finance record. Nil when saved, else why not.
    func addFinance(_ kind: FinanceKind, id: String, fields: [String: JSONValue]) async -> String? {
        guard let writer = liveWriter else { return "Unlock Smith first." }
        return await financeSave(refreshes: kind == .bills) { try await writer.addFinance(kind, id: id, fields: fields) }
    }

    /// A finance record changed on a fresh read. Nil when saved, else why not.
    func updateFinance(_ kind: FinanceKind, id: String,
                       _ change: @escaping @Sendable ([String: JSONValue]) throws -> [String: JSONValue]?) async -> String? {
        guard let writer = liveWriter else { return "Unlock Smith first." }
        return await financeSave(refreshes: kind == .bills) { try await writer.updateFinance(kind, id: id, change) }
    }

    /// Deletes a finance record (Chronicles keeps a copy to put back). Nil when it went.
    func deleteFinance(_ kind: FinanceKind, id: String) async -> String? {
        guard let writer = liveWriter else { return "Unlock Smith first." }
        return await financeSave(refreshes: kind == .bills) { try await writer.deleteFinance(kind, id: id) }
    }

    func setBalance(_ snapshot: BalanceSnapshot) async -> String? {
        guard let writer = liveWriter else { return "Unlock Smith first." }
        return await financeSave { try await writer.setBalance(snapshot) }
    }

    func setIncome(monthlyCents: Int) async -> String? {
        guard let writer = liveWriter else { return "Unlock Smith first." }
        return await financeSave { try await writer.setIncome(monthlyCents: monthlyCents) }
    }

    /// A finance save: nil when it went, else why not in words. A bill's change brings the day's
    /// picture up to date (Today shows bills due); nothing else there depends on these figures.
    private func financeSave(refreshes: Bool = false, _ write: () async throws -> Void) async -> String? {
        do {
            try await write()
            if refreshes { await refreshAfterWrite() }
            return nil
        } catch ChroniclesError.keyChanged {
            Self.forgetQuickUnlock(); lock(); return ChroniclesError.keyChanged.errorDescription
        } catch {
            return "That didn’t save: \(error.localizedDescription)"
        }
    }
}

/// Why the Finance screen can't show anything.
enum FinanceProblem: Error, Equatable {
    case locked
    case other(String)
}

// MARK: Apple Health

/// Apple Health brought into Chronicles (read on the iPad by `AppleHealth`; the rules are
/// `AppleHealthSync`'s). Each respects what is kept from AI in Chronicles.
extension ChroniclesConnection {
    /// Apple Health's figures for each day into its own day record (in the Apple Health topic, made
    /// the first time), one a day, writing only the days that change. The wellness card is never
    /// touched: only they and Sam, in a conversation, change it. Nil when done, else why not.
    func bringInAppleHealthDays(_ days: [AppleHealthSync.DayFigures]) async -> String? {
        guard let writer = liveWriter, let sync else { return "Unlock Smith first." }
        // Cards an earlier sync wrote on are put back first
        if let problem = await repairWellnessCards() { return problem }
        let topicName = SmithTopics.appleHealth
        var topic = await sync.topicID(named: [topicName])
        if let topic, hiddenTopicIDs.contains(topic) {
            return "\(topicName) is kept from AI in Chronicles, so Apple Health's figures weren't brought in."
        }
        if topic == nil, await createTopic(named: topicName) == nil { topic = await sync.topicID(named: [topicName]) }
        guard let topic else { return lastError ?? "The \(topicName) topic couldn't be made in Chronicles." }
        // One record a day: any extra (a record made twice) removed, and each day's looked up fresh,
        // with the ones made this session that Chronicles hasn't sent back yet
        var records = await sync.freshEntries(widgets: [WellnessDay.appleHealthWidget])
        let extras = AppleHealthSync.extraDayRecords(records)
        if !extras.isEmpty {
            guard await save({ for id in extras { _ = try await writer.deleteEntry(id: id) } }) else { return lastError }
            records.removeAll { extras.contains($0.id) }
        }
        let held = Dictionary(records.map { ($0.metadata["_customFields"]?["date"]?.string ?? "", $0) }) { first, _ in first }
        let pending = days.compactMap { figures -> (day: String, fields: [String: JSONValue], recordID: Int?)? in
            guard let fields = AppleHealthSync.dayRecordFields(figures) else { return nil }
            let record = held[figures.day]
            if let record, record.metadata["_customFields"]?.object == fields { return nil }
            return (figures.day, fields, record?.id ?? newAppleHealthDays[figures.day])
        }
        guard !pending.isEmpty else { return nil }
        let saved = await save {
            for day in pending {
                let id = try await writer.saveAppleHealthDay(day.fields, recordID: day.recordID, topicID: topic)
                newAppleHealthDays[day.day] = id
            }
        }
        return saved ? nil : lastError
    }

    /// Wellness cards an earlier Smith wrote on or made, put right: Apple's figures taken off, the cards
    /// it made (or duplicated) removed, their own answers kept, and every card with nothing on it removed.
    /// After each sync (an older build on another device may still make them). Nil when done, else why not.
    @discardableResult
    func repairWellnessCards() async -> String? {
        guard !repairingWellnessCards else { return nil }
        guard let writer = liveWriter, let sync else { return "Unlock Smith first." }
        // Taken at once, so a second call while this one writes does nothing; given back when done
        repairingWellnessCards = true
        defer { repairingWellnessCards = false }
        let cards = await sync.freshEntries(widgets: [WellnessDay.checkInWidget])
        let (fixes, touchedRemoved) = AppleHealthSync.cardRepairs(cards)
        // And every card with nothing on it (made by an earlier Smith, on any device)
        let remove = Array(Set(touchedRemoved + AppleHealthSync.emptyCards(cards, today: Day.key()))).sorted()
        let repairs = fixes.filter { !remove.contains($0.id) }
        guard !repairs.isEmpty || !remove.isEmpty else { return nil }
        let saved = await save {
            for repair in repairs { try await writer.repairCheckIn(repair) }
            for id in remove { _ = try await writer.deleteEntry(id: id) }
        }
        return saved ? nil : lastError
    }

    /// New workouts as Exercise entries. Returns the ids now in Chronicles (added, or there already)
    /// and why any weren't.
    func bringInWorkouts(_ workouts: [AppleHealthSync.Workout]) async -> (broughtIn: Set<String>, problem: String?) {
        guard !workouts.isEmpty else { return ([], nil) }
        guard let writer = liveWriter, let sync else { return ([], "Unlock Smith first.") }
        guard let topic = await sync.topicID(named: ["Exercise"]) else {
            return ([], "There's no Exercise topic in Chronicles, so workouts from Apple Health weren't brought in.")
        }
        guard !hiddenTopicIDs.contains(topic) else {
            return ([], "Exercise is kept from AI in Chronicles, so workouts from Apple Health weren't brought in.")
        }
        let already = Set(await sync.visibleEntries().compactMap { $0.metadata["_appleHealthID"]?.string })
        var broughtIn = Set(workouts.map(\.id).filter(already.contains))
        let new = workouts.filter { !already.contains($0.id) }
        guard !new.isEmpty else { return (broughtIn, nil) }
        let saved = await save {
            for workout in new {
                let made = AppleHealthSync.exerciseEntry(workout, exerciseTopicID: topic)
                _ = try await writer.createEntry(content: made.content, metadata: made.metadata)
                broughtIn.insert(workout.id)
            }
        }
        return (broughtIn, saved ? nil : lastError)
    }

    /// Doses taken or skipped in Apple Health, ticked on the matching medication. Returns the doses
    /// ticked, why any weren't, and the Apple Health names that match no medication in Chronicles.
    func bringInDoses(_ doses: [AppleHealthSync.Dose], medications: [Medication]) async -> (ticked: Set<String>, problem: String?, unmatched: Set<String>) {
        guard !doses.isEmpty else { return ([], nil, []) }
        guard let writer = liveWriter else { return ([], "Unlock Smith first.", []) }
        guard !hiddenFeatures.contains("doses") else {
            return ([], "Medications are kept from AI in Chronicles, so doses from Apple Health weren't ticked.", [])
        }
        var ticked = Set<String>(), unmatched = Set<String>()
        let matched = doses.compactMap { dose -> (dose: AppleHealthSync.Dose, tick: AppleHealthSync.DoseTick)? in
            guard let tick = AppleHealthSync.tick(dose, medications: medications) else { unmatched.insert(dose.medicationName); return nil }
            return (dose, tick)
        }
        guard !matched.isEmpty else { return ([], nil, unmatched) }
        let saved = await save {
            for (dose, tick) in matched {
                if let time = tick.scheduledTime {
                    _ = try await writer.logDose(medicationID: tick.medicationID, scheduledTime: time, date: tick.day, status: tick.status, takenAt: tick.takenAt)
                } else {
                    _ = try await writer.logAsNeededDose(medicationID: tick.medicationID, date: tick.day, now: dose.logged)
                }
                ticked.insert(dose.id)
            }
        }
        return (ticked, saved ? nil : lastError, unmatched)
    }
}
