import Foundation
import CryptoKit
import Observation
import SmithCore

/// All of Smith's data on this device. Nothing is hosted: each part is an
/// encrypted file in the app's private folder (see `EncryptedFile`).
///
/// - `snapshot`: what Smith keeps from Chronicles (no journal text, no money amounts)
/// - `journal`: the journal vault — summaries per entry, never entry text
/// - `aboutYou`, `conversations`, `letters`: Smith's own data, never touched by imports
@MainActor @Observable
final class SmithStore {
    private(set) var snapshot: ChroniclesSnapshot? { didSet { liveSnapshot.set(snapshot) } }
    /// The snapshot as it is right now, for Smith's tools: they run off the main actor
    /// during a reply, and one that reads after another wrote must see what was written.
    nonisolated let liveSnapshot = Latest<ChroniclesSnapshot?>(nil)
    private(set) var journal: [JournalRecord] = []
    var aboutYou = AboutYouStore() {
        didSet {
            save(aboutYou, "about-you.smith"); smithDataChanged()
            linkSummaries(toDeletedSince: oldValue)
        }
    }
    private(set) var conversations: [ConversationSummary] = []
    private(set) var conversationTombstones: [Tombstone] = []
    /// The memory summary as last written (derived from `aboutYou`; see `MemorySummary`).
    var memorySummary = MemorySummary.Cache() {
        didSet { if memorySummary != oldValue { save(memorySummary, "memory-summary.smith") } }
    }
    private(set) var letters: [Letter] = []
    /// What the pre-turn guidance raised lately, so new conversations don't open the same threads again.
    var raisedRecently = RaisedRecently() {
        didSet { if raisedRecently != oldValue { save(raisedRecently, "raised-recently.smith") } }
    }
    private(set) var letterTombstones: [Tombstone] = []
    /// Kept in Chronicles ("Smith reminders"); this is the device's copy.
    private(set) var reminders: [Reminder] = []
    /// The companion formed from the questionnaire and kept (nil until one is), and the answers
    /// it was formed from. Personal: sealed in the vault, in memory only while unlocked.
    private(set) var companionIdentity: CompanionIdentity?
    private(set) var questionnaireAnswers: QuestionnaireAnswers?
    /// How the companion has developed: where its interests came up, what it noted, what reflection
    /// changed. Kept with the companion, and kept when the questionnaire is taken again (it is history).
    private(set) var identityJournal = IdentityJournal()
    /// The saved companion is on the disk but won't open: it is never taken as "none yet" (the
    /// questionnaire isn't offered again on its own), and only a companion kept on purpose replaces it.
    private(set) var companionIdentityUnreadable = false
    /// The reminders changed (here or from Chronicles): their notifications are set again.
    var onRemindersChanged: (() -> Void)?
    var settings = SmithSettings() {
        didSet {
            guard settings != oldValue else { return }
            save(settings, "settings.smith")
        }
    }
    /// A save that didn't reach the disk, in words for the screen (so a change that
    /// wasn't kept is never silent).
    var onSaveFailed: ((String) -> Void)?

    /// False while the storage key can't be read (see `Keychain.storageKey`): what is
    /// in memory is then just defaults, and saving it would write over the real files.
    private(set) var loaded = false
    /// Memories, letters or summaries are on the disk but couldn't be opened. Smith's
    /// copy in Chronicles must then be taken as it is, never "tidied" to match an empty device.
    private(set) var smithRecordsUnreadable = false
    /// The saved copy of the day's picture or the journal summaries is on the disk but won't
    /// open. It is never saved over (an empty one would replace it) until it is removed
    /// (Remove Chronicles data, or Erase everything).
    private(set) var chroniclesDataUnreadable = false
    /// After a late load, for the parts that read the settings when they were made.
    var onLoaded: (() -> Void)?
    /// Smith was unlocked and the personal files are open (drafts kept at the lock come back).
    var onVaultOpened: (() -> Void)?
    /// Smith is locking and the vault key is still here: the last chance to seal what is in memory.
    var onBeforeVaultCloses: (() -> Void)?
    /// After "Erase everything": the agreement with Chronicles goes too.
    var onErased: (() -> Void)?

    init() { load() }

    /// Chronicles' copy of the memories, letters and summaries is now this device's:
    /// the files that couldn't be opened are written afresh, and ordinary syncing resumes.
    func smithRecordsRecovered() {
        guard smithRecordsUnreadable, loaded else { return }
        smithRecordsUnreadable = false
        save(aboutYou, "about-you.smith")
        save(Records(items: conversations, tombstones: conversationTombstones), "conversations.smith")
        save(Records(items: letters, tombstones: letterTombstones), "letters.smith")
        save(reminders, "reminders.smith")
    }

    /// Called when the app comes forward: loads what couldn't be read at launch.
    func loadIfNeeded() {
        guard !loaded, EncryptedFile.isAvailable else { return }
        load()
        onLoaded?()
    }

    private func load() {
        guard EncryptedFile.isAvailable else { return }
        // Loading is not a change: nothing is saved back (`loaded` is still false, so
        // `save` does nothing) or sent to Chronicles from here
        applyingFromChronicles = true
        defer { applyingFromChronicles = false }
        switch EncryptedFile.load(SmithSettings.self, "settings.smith", defaults: SmithSettings()) {
        case .value(let saved): settings = saved
        case .missing: break
        // There, but it won't open: the defaults in memory must not be saved over it (the
        // account's privacy choices and the lock timer are in there). `loaded` stays false.
        case .unreadable: return
        }
        loaded = true
        EncryptedFile.acceptsLegacyDeviceKey = !settings.vaultFilesNameBound
        // Settings (or another device-key file) in the form from before files were bound to their names
        resealLegacyFiles()
        RequestLogStore.start()
        // Everything personal waits for Smith to be unlocked (`openVault`)
    }

    /// Smith was unlocked: the personal files can be opened now. They are sealed under
    /// a key made from the Chronicles master key, which exists only while unlocked.
    func openVault(_ key: SymmetricKey) {
        EncryptedFile.setVaultKey(key)
        let wasLoaded = loaded
        loaded = false   // loading is not a change: nothing is saved back from here
        applyingFromChronicles = true
        defer { applyingFromChronicles = false; loaded = wasLoaded; resealLegacyFiles(); onVaultOpened?() }
        // Each of Smith's own files is read once. One that is there but won't open or
        // decode is "unreadable", never "empty": an empty list here would be sent to
        // Chronicles as "everything was deleted".
        var unreadable = false
        func opened<T: Codable>(_ type: T.Type, _ name: String, defaults: T? = nil) -> T? {
            switch EncryptedFile.load(type, name, defaults: defaults) {
            case .value(let openedValue): return openedValue
            case .missing: return nil
            case .unreadable: unreadable = true; return nil
            }
        }
        let savedAboutYou = opened(AboutYouStore.self, "about-you.smith", defaults: AboutYouStore())
        let savedConversations = opened(Records<ConversationSummary>.self, "conversations.smith")
        let savedLetters = opened(Records<Letter>.self, "letters.smith")
        let savedReminders = opened([Reminder].self, "reminders.smith")
        smithRecordsUnreadable = unreadable
        // The Chronicles copy the same way: one that won't open is flagged, and never saved over
        unreadable = false
        snapshot = opened(ChroniclesSnapshot.self, "chronicles.smith")
        journal = opened([JournalRecord].self, "journal-vault.smith") ?? []
        chroniclesDataUnreadable = unreadable
        aboutYou = savedAboutYou ?? AboutYouStore()
        conversations = savedConversations?.items ?? []; conversationTombstones = savedConversations?.tombstones ?? []
        letters = savedLetters?.items ?? []; letterTombstones = savedLetters?.tombstones ?? []
        reminders = savedReminders ?? []
        memorySummary = EncryptedFile.read(MemorySummary.Cache.self, "memory-summary.smith") ?? MemorySummary.Cache()
        raisedRecently = EncryptedFile.read(RaisedRecently.self, "raised-recently.smith") ?? RaisedRecently()
        loadCompanionFormation()
        aboutYou.keepAll()
        RequestLogStore.open()
    }

    /// Files read in an older form (personal ones under the old device key, or any sealed
    /// before files were bound to their names) are sealed again as they are written now, with
    /// the same contents, so the older form is no longer needed to open them. Once every
    /// personal file on the disk opens in the new form under the vault key, the old device
    /// key is no longer accepted for personal files.
    private func resealLegacyFiles() {
        guard loaded else { return }
        var names = EncryptedFile.takeLegacyReads()
        let migrating = !settings.vaultFilesNameBound && EncryptedFile.vaultIsOpen
        // Until the migration is done, every personal file is checked (some are read elsewhere, later)
        if migrating { names.formUnion(EncryptedFile.personalFiles) }
        var everyPersonalFileBound = true
        for name in names.sorted() where EncryptedFile.exists(name) {
            let bound = EncryptedFile.resealRaw(name)
            // drafts.smith is only ever written in the new form; one that won't open was
            // left by another account and must not hold the migration open for good
            if !bound, EncryptedFile.personalFiles.contains(name), name != LockedDrafts.file { everyPersonalFileBound = false }
        }
        if migrating, everyPersonalFileBound {
            updateLocalSettings { updated in updated.vaultFilesNameBound = true }
            EncryptedFile.acceptsLegacyDeviceKey = false
        }
    }

    /// Smith locked: the key goes, and so does everything personal held in memory.
    func closeVault() {
        // What is being written is sealed while the key is still here
        onBeforeVaultCloses?()
        // A request-log save still waiting is written now, while it can still be sealed
        RequestLogStore.close()
        // The key first, so clearing the values below can't write empty files over the real ones
        EncryptedFile.setVaultKey(nil)
        applyingFromChronicles = true
        defer { applyingFromChronicles = false }
        snapshot = nil; journal = []
        aboutYou = AboutYouStore()
        conversations = []; conversationTombstones = []
        letters = []; letterTombstones = []
        // The list leaves memory; notifications already set still arrive while Smith is locked
        reminders = []
        memorySummary = MemorySummary.Cache()
        raisedRecently = RaisedRecently()
        companionIdentity = nil; questionnaireAnswers = nil; identityJournal = IdentityJournal(); companionIdentityUnreadable = false
        smithRecordsUnreadable = false
        chroniclesDataUnreadable = false
    }

    struct Records<T: Codable>: Codable { var items: [T]; var tombstones: [Tombstone] }

    private func save<T: Encodable>(_ value: T, _ name: String) {
        guard loaded else { return }
        if !EncryptedFile.write(value, name), let problem = EncryptedFile.lastWriteError { onSaveFailed?(problem) }
    }

    // MARK: settings

    func updateSettings(_ change: (inout SmithSettings) -> Void) {
        var updated = settings
        change(&updated)
        updated.updatedAt = Date()
        settings = updated
    }

    /// Device-only changes that shouldn't win a sync (voices, bookmarks, greeting day).
    func updateLocalSettings(_ change: (inout SmithSettings) -> Void) {
        var updated = settings
        change(&updated)
        settings = updated
    }

    // MARK: Chronicles data

    /// Only what changed is written: a refresh that brought nothing new (most of them)
    /// doesn't encode, seal and rewrite the whole journal vault.
    ///
    /// While the saved copy won't open (`chroniclesDataUnreadable`), the new data is used in
    /// memory but not saved over it; that is said once.
    func replaceChronicles(_ newSnapshot: ChroniclesSnapshot, journal records: [JournalRecord]) {
        if chroniclesDataUnreadable, !toldChroniclesDataUnreadable, newSnapshot != snapshot || records != journal {
            toldChroniclesDataUnreadable = true
            onSaveFailed?("Smith’s saved copy of your Chronicles data won’t open, so it isn’t being replaced. To start it afresh, use Remove Chronicles data from this device.")
        }
        if newSnapshot != snapshot {
            snapshot = newSnapshot
            if !chroniclesDataUnreadable { save(newSnapshot, "chronicles.smith") }
        }
        if records != journal {
            journal = records
            if !chroniclesDataUnreadable { save(records, "journal-vault.smith") }
        }
    }
    private var toldChroniclesDataUnreadable = false

    var journalDigestText: String? {
        let today = Day.key()
        return JournalDigest.make(from: journal, today: today, neverMention: settings.neverMentionTopics)
            .text(today: today, mode: settings.journalMode)
    }

    /// Tagged journal and topic entries Smith may see: none while journal sharing is
    /// off, never one in a "never mention" topic. Day, topic and tags only.
    var taggedEntries: [TaggedEntry] {
        TaggedEntry.visible(journal, mode: settings.journalMode, neverMention: settings.neverMentionTopics,
                            topics: snapshot?.topics ?? [:])
    }

    // MARK: conversations

    func addConversation(_ summary: ConversationSummary) {
        conversations.append(summary)
        saveConversations()
    }

    func editConversation(_ conversationID: UUID, text: String, noteIDs: [UUID]? = nil) {
        guard let conversationIndex = conversations.firstIndex(where: { conversation in conversation.id == conversationID }) else { return }
        conversations[conversationIndex].text = text
        if let noteIDs { conversations[conversationIndex].noteIDs = Array(Set((conversations[conversationIndex].noteIDs ?? []) + noteIDs)) }
        conversations[conversationIndex].updatedAt = Date()
        saveConversations()
    }

    /// Notes deleted since `previous` (here, or on another device): the summaries that resemble one
    /// are linked to it, so they stay out of what Smith sees while it is deleted.
    private func linkSummaries(toDeletedSince previous: AboutYouStore) {
        // A duplicate merged into another isn't gone from memory: its summaries stay as they are
        let marked = Set(aboutYou.erased.map(\.id))
        let present = Set(aboutYou.facts.map(\.id))
        let gone = previous.facts.filter { fact in marked.contains(fact.id) && !present.contains(fact.id) }
        guard !gone.isEmpty else { return }
        let linked = SummaryLinks.link(conversations, toDeleted: gone)
        guard linked != conversations else { return }
        conversations = linked
        saveConversations()
        // Sent to Chronicles even when the deletion came from there, or the next sync would
        // bring the summaries back unlinked (the send waits a moment, so it follows this sync)
        if applyingFromChronicles { onSmithDataChanged?() }
    }

    func deleteConversation(_ conversationID: UUID) {
        conversations.removeAll { conversation in conversation.id == conversationID }
        conversationTombstones.append(Tombstone(id: conversationID, deletedAt: Date()))
        saveConversations()
    }

    func clearConversations() {
        conversationTombstones += conversations.map { conversation in Tombstone(id: conversation.id, deletedAt: Date()) }
        conversations = []
        saveConversations()
    }

    private func saveConversations() {
        save(Records(items: conversations, tombstones: conversationTombstones), "conversations.smith")
        smithDataChanged()
    }

    // MARK: reminders

    /// Adds a reminder, or replaces the one with the same id.
    func saveReminder(_ reminder: Reminder) {
        if let reminderIndex = reminders.firstIndex(where: { saved in saved.id == reminder.id }) { reminders[reminderIndex] = reminder } else { reminders.append(reminder) }
        saveReminders()
    }

    func deleteReminder(_ reminderID: UUID) {
        reminders.removeAll { reminder in reminder.id == reminderID }
        saveReminders()
    }

    private func saveReminders() {
        save(reminders, "reminders.smith")
        smithDataChanged()
        onRemindersChanged?()
    }

    // MARK: letters

    func keep(_ letter: Letter) {
        letters.append(letter)
        saveLetters()
    }

    /// Heart a letter, or un-heart it.
    func setFavorite(_ letterID: UUID, _ favorite: Bool) {
        guard let letterIndex = letters.firstIndex(where: { letter in letter.id == letterID }) else { return }
        letters[letterIndex].favorite = favorite
        letters[letterIndex].updatedAt = Date()
        saveLetters()
    }

    func deleteLetter(_ letterID: UUID) {
        letters.removeAll { letter in letter.id == letterID }
        letterTombstones.append(Tombstone(id: letterID, deletedAt: Date()))
        saveLetters()
    }

    private func saveLetters() {
        save(Records(items: letters, tombstones: letterTombstones), "letters.smith")
        smithDataChanged()
    }

    // MARK: the companion's identity

    static let companionIdentityFile = "companion-identity.smith"

    /// What the companion file holds: the answers, the companion formed from them, and how it has
    /// developed since, kept together. A file saved before the journal existed opens with an empty one.
    struct CompanionFormation: Codable {
        var answers: QuestionnaireAnswers
        var identity: CompanionIdentity
        var journal: IdentityJournal

        init(answers: QuestionnaireAnswers, identity: CompanionIdentity, journal: IdentityJournal) {
            self.answers = answers; self.identity = identity; self.journal = journal
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            answers = try container.decode(QuestionnaireAnswers.self, forKey: .answers)
            identity = try container.decode(CompanionIdentity.self, forKey: .identity)
            journal = try container.decodeIfPresent(IdentityJournal.self, forKey: .journal) ?? IdentityJournal()
        }
    }

    /// Read at unlock. One that is there but won't open or decode is flagged, never taken as empty.
    private func loadCompanionFormation() {
        switch EncryptedFile.load(CompanionFormation.self, Self.companionIdentityFile) {
        case .value(let formation):
            companionIdentity = formation.identity; questionnaireAnswers = formation.answers; identityJournal = formation.journal
            companionIdentityUnreadable = false
        case .missing:
            companionIdentity = nil; questionnaireAnswers = nil; identityJournal = IdentityJournal(); companionIdentityUnreadable = false
        case .unreadable:
            companionIdentity = nil; questionnaireAnswers = nil; identityJournal = IdentityJournal(); companionIdentityUnreadable = true
        }
    }

    /// Writes the companion file as it is in memory. Only with a companion and its answers: one that
    /// wouldn't open is never written over by anything but a companion kept on purpose.
    private func saveCompanionFormation() {
        guard let companionIdentity, let questionnaireAnswers else { return }
        save(CompanionFormation(answers: questionnaireAnswers, identity: companionIdentity, journal: identityJournal),
             Self.companionIdentityFile)
    }

    /// The companion's journal changed (an interest came up, something it noted): kept at once.
    func updateIdentityJournal(_ journal: IdentityJournal) {
        guard companionIdentity != nil, journal != identityJournal else { return }
        identityJournal = journal
        saveCompanionFormation()
    }

    /// Reflection changed who the companion is: the new identity is kept with its journal.
    func updateDevelopedIdentity(_ identity: CompanionIdentity, journal: IdentityJournal) {
        guard companionIdentity != nil, identity != companionIdentity || journal != identityJournal else { return }
        companionIdentity = identity
        identityJournal = journal
        saveCompanionFormation()
    }

    /// Keeps a newly formed companion with the answers it came from, in place of any before it
    /// (also one that wouldn't open: keeping a new one is a deliberate choice). The journal stays:
    /// how the companion developed is history, and goes on from here. When they confirm
    /// a voice on the voice page, it becomes the companion's linguistic voice in Settings; without
    /// one, the voice already set stays.
    func keepCompanionIdentity(_ identity: CompanionIdentity, answers: QuestionnaireAnswers, confirmedVoiceID: String?) {
        companionIdentity = identity
        questionnaireAnswers = answers
        companionIdentityUnreadable = false
        saveCompanionFormation()
        if let confirmedVoiceID, let library = LinguisticLibrary.bundled, library.profile(id: confirmedVoiceID) != nil {
            updateSettings { settings in
                settings.linguisticProfileID = confirmedVoiceID
                settings.linguisticLibraryVersion = library.libraryVersion
            }
        }
    }

    // MARK: Smith's records in Chronicles

    /// Called when memories, letters or summaries change here (to send them to Chronicles).
    var onSmithDataChanged: (() -> Void)?
    private var applyingFromChronicles = false
    private func smithDataChanged() { if !applyingFromChronicles { onSmithDataChanged?() } }

    /// Everything that lives in Chronicles, as records.
    var smithRecords: [SmithRecord] {
        // (Old "won't learn again" markers are left out: absent here, they are deleted from Chronicles)
        aboutYou.facts.map(SmithRecord.fact)
            + letters.map(SmithRecord.letter) + conversations.map(SmithRecord.conversation) + reminders.map(SmithRecord.reminder)
    }

    /// What Chronicles holds, now this device's copy (kept for when it's locked or offline).
    func applySmithRecords(_ records: [SmithRecord]) {
        applyingFromChronicles = true
        defer { applyingFromChronicles = false }
        let before = aboutYou
        var updatedAboutYou = aboutYou
        updatedAboutYou.applySyncedFacts(records.compactMap { record in if case .fact(let fact) = record { fact } else { nil } })
        if updatedAboutYou != aboutYou { aboutYou = updatedAboutYou }
        let newLetters = records.compactMap { record in if case .letter(let letter) = record { letter } else { nil } }.sorted { earlier, later in earlier.date < later.date }
        if newLetters != letters { letters = newLetters; saveLetters() }
        let newConversations = records.compactMap { record in if case .conversation(let conversation) = record { conversation } else { nil } }.sorted { earlier, later in earlier.day < later.day }
        if newConversations != conversations { conversations = newConversations; saveConversations() }
        // The summaries just read may not be linked yet to a note deleted in this same sync
        linkSummaries(toDeletedSince: before)
        let newReminders = records.compactMap { record in if case .reminder(let reminder) = record { reminder } else { nil } }
        if newReminders != reminders { reminders = newReminders; saveReminders() }
    }

    // MARK: erasing

    /// Deletes only the Chronicles data kept here (the day's picture and the
    /// journal summaries). Memory, conversation summaries, letters and settings stay.
    func clearChroniclesData() {
        EncryptedFile.delete("chronicles.smith")
        EncryptedFile.delete("journal-vault.smith")
        snapshot = nil; journal = []
        chroniclesDataUnreadable = false; toldChroniclesDataUnreadable = false
        updateLocalSettings { settings in settings.chroniclesHome = nil; settings.chroniclesWallpaper = nil }
    }

    /// Wipes everything Smith stores on this device.
    func eraseAll() {
        // Erasing this device is not deleting from Chronicles: nothing here counts as a change to send
        applyingFromChronicles = true
        defer { applyingFromChronicles = false }
        snapshot = nil; journal = []; aboutYou = AboutYouStore(); conversations = []; letters = []
        conversationTombstones = []; letterTombstones = []; reminders = []; settings = SmithSettings()
        memorySummary = MemorySummary.Cache()
        raisedRecently = RaisedRecently()
        companionIdentity = nil; questionnaireAnswers = nil; identityJournal = IdentityJournal(); companionIdentityUnreadable = false
        onRemindersChanged?()
        // Last, so the saves the lines above trigger don't put files back
        for fileName in ["chronicles.smith", "journal-vault.smith", "about-you.smith", "conversations.smith", "letters.smith",
                  "reminders.smith", "settings.smith", "smith-cloud.smith", "memory-summary.smith", LockedDrafts.file,
                         Self.companionIdentityFile] {
            EncryptedFile.delete(fileName)
        }
        RequestLogStore.erase()
        smithRecordsUnreadable = false
        chroniclesDataUnreadable = false; toldChroniclesDataUnreadable = false
        // Every saved secret goes: the AI keys, the quick-unlock copy, and the storage key
        // (a fresh one is made at the next save; also the way out when the old one won't open)
        Keychain.eraseAll()
        for key in ["lastSync", "requestLogOn", "todayShoppingList", "fahrenheit"] { UserDefaults.standard.removeObject(forKey: key) }
        EncryptedFile.setVaultKey(nil)
        EncryptedFile.acceptsLegacyDeviceKey = true
        loaded = true
        onErased?()
    }
}
