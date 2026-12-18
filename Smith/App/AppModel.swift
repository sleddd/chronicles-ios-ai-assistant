import Foundation
import Observation
import SwiftUI
import SmithCore

/// Ties the pieces together: store, brain, voice, weather and sync.
@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    let store: SmithStore
    let voice: VoiceIO
    let weather: WeatherService
    let brain: SmithBrain
    let chronicles: ChroniclesConnection
    let safety: SafetyCenter
    /// The day's boxes ticked on Home and Today.
    let ticker: DayTicker
    /// The focus session under way, and the minutes done today.
    let focus = FocusTimer()
    /// Apple Health, read on the iPad and brought into Chronicles.
    let appleHealth = AppleHealth()
    /// Health → Reports' AI insights (kept while the app is open).
    var healthInsights = HealthInsightsState()

    var importMessage: String?
    /// The typing box (shared, so a stopped or edited message can come back to it).
    var draft = "" { didSet { if draftFromVoice, !hasDraft { draftFromVoice = false } } }
    /// What's typed on the Letters, Reminders and Today pages (kept across a change of tab).
    var pageDrafts = PageDrafts()
    var pendingOlderImport: URL?
    var showChat = false
    /// Where the companion's name tag is on screen (global coordinates): the chat panel hangs from it.
    var nameTagFrame: CGRect = .zero
    /// The chat fills the whole window instead of hanging under the name tag (kept until switched back).
    var chatFullScreen = false
    /// The tab showing along the bottom bar.
    var tab: AppTab = .home
    /// The screens opened on top of the current tab's own (one stack: only one tab shows at a time).
    var navigationPath = NavigationPath()
    /// The list of every screen, opened from More in the bar.
    var showMore = false
    /// The stopwatch on tasks (time tracked per task, today).
    let stopwatch = TaskStopwatch()
    /// Which tab of the Today screen is showing (Home's shortcuts open the right one).
    /// The entry editor is open (from the + on any screen).
    var showEntryEditor = false
    /// The add-a-task sheet is open.
    var showAddTask = false
    /// The task open in its sheet (tapped on Home or Today), if any.
    var openTask: OpenedTask?
    /// A goal, milestone, new task, or part of the vision open to change (from Planning), if any.
    var openPlanItem: PlanEditorItem?
    /// What was typed in the entry editor and not yet saved: it is there again next time it opens.
    var entryDraft = EntryDraft()
    /// There is an AI to talk to. Without one Home is a greeting and the day, with no Sam and no message bar.
    var hasAI: Bool { APIKeys.ready(store.settings) }
    /// The first-run companion questionnaire is still to be offered: there is an AI to talk to, it
    /// hasn't been answered or skipped, and no companion is saved (nor one that won't open). People
    /// who chose a voice before the questionnaire existed are offered it once too; their voice stays
    /// unless they choose another on the voice page that follows it.
    var needsCompanionQuestionnaire: Bool {
        hasAI && !store.settings.companionQuestionnaireDone
            && store.companionIdentity == nil && !store.companionIdentityUnreadable
    }

    /// Finishes the questionnaire sheet, first run or from Settings. A kept companion is saved with
    /// its answers (and the voice confirmed on the voice page, if one was); leaving keeps everything
    /// as it was. Either way the first-run questionnaire and voice choice count as answered, on
    /// every device, so neither is asked again on its own.
    func finishCompanionFormation(_ outcome: CompanionFormationSheet.Outcome) {
        if case .kept(let answers, let identity, let confirmedVoiceID) = outcome {
            store.keepCompanionIdentity(identity, answers: answers, confirmedVoiceID: confirmedVoiceID)
        }
        store.updateSettings { settings in
            settings.companionQuestionnaireDone = true
            settings.voiceStyleOnboardingDone = true
        }
    }
    /// What fills the main window under the tabs.
    enum Page: Equatable { case home, today, goals, reminders, aboutMe, letters, settings }
    var page: Page = .home { didSet { if page != .letters { lettersBoxOpen = false } } }
    /// The Letters page is showing the Letters box.
    var lettersBoxOpen = false
    var deleteSourceOffer: URL?


    private init() {
        store = SmithStore()
        voice = VoiceIO()
        weather = WeatherService()
        chronicles = ChroniclesConnection(store: store)
        ticker = DayTicker(chronicles: chronicles)
        safety = SafetyCenter(chronicles: chronicles)
        brain = SmithBrain(store: store, voice: voice, weather: weather, chronicles: chronicles, safety: safety)
        migrateSettings()
        applyVoiceSettings()
        store.onLoaded = { [unowned self] in
            self.migrateSettings()
            self.chronicles.storeLoaded()
            self.applyVoiceSettings()
        }
        chronicles.onLock = { [unowned self] in self.lockedOut() }
        // The half-written drafts are sealed in the vault while its key is still here, and come back at unlock
        store.onBeforeVaultCloses = { [unowned self] in self.sealDraftsForLock() }
        store.onVaultOpened = { [unowned self] in
            self.restoreDraftsAfterUnlock()
            // What can be recalled, brought up to date in the background
            self.brain.recall.refresh(force: true)
            // A conversation cut off before it was summed up (the app quit) is summed up now
            Task { await self.brain.sumUpConversationCutOff() }
            // Apple's on-device model loaded now, so the first message is read by it and not the fallback
            OnDeviceEmotionReader.prewarm()
        }
        chronicles.onAIChoiceChanged = { [unowned self] in self.brain.refreshHeadline() }
        ReminderNotifier.shared.start()
        // Not while locked, when the list is out of memory and the notifications already set
        // must stay. (An emptied list is "Erase everything": those are cancelled.)
        store.onRemindersChanged = { [unowned self] in
            if self.chronicles.isUnlocked || self.store.reminders.isEmpty { ReminderNotifier.shared.sync(self.store.reminders) }
        }
        // A change that couldn't be saved is said, once, rather than lost quietly at the next launch
        store.onSaveFailed = { [unowned self] problem in if self.importMessage == nil { self.importMessage = problem } }
        weather.placeProvider = { [unowned self] in self.weatherPlace }
        // Listening ended without anything heard being handed over: the next thing said
        // is not headed for the typing box, and a conversation cut off is not still "on"
        voice.onInterrupted = { [weak self] in self?.brain.conversationMode = false; self?.handsFree = false }
    }

    /// Smith locked: whatever was under way stops, a hands-free conversation ends (so the wake
    /// word listens again), and the screens and sheets open over the day close.
    private func lockedOut() {
        brain.lockedOut()
        brain.conversationMode = false
        handsFree = false
        openTask = nil
        openPlanItem = nil
        showEntryEditor = false
        showAddTask = false
        showMore = false
        navigationPath = NavigationPath()
        EmoteText.forgetCachedLines()
        // (The chat itself stays in memory: ending the conversation now would drop its summary,
        // which can only be written while unlocked. See `SmithBrain.endConversation`.)
    }

    /// Locking, with the vault key still here: what was being written (the message box, the
    /// quick entry, the Letters, Reminders and Today pages) is sealed in the vault and leaves
    /// memory. If it couldn't be sealed it stays, rather than a half-written entry being lost.
    private func sealDraftsForLock() {
        let drafts = LockedDrafts(messageBox: draft, entry: entryDraft, pages: pageDrafts)
        if !drafts.isEmpty {
            guard EncryptedFile.vaultIsOpen, EncryptedFile.write(drafts, LockedDrafts.file) else { return }
        }
        draft = ""; draftFromVoice = false
        entryDraft = EntryDraft()
        pageDrafts = PageDrafts()
    }

    /// Unlocked: the drafts sealed at the lock come back (anything typed since is kept), and
    /// their file goes. One that won't open is left where it is.
    private func restoreDraftsAfterUnlock() {
        guard case .value(let drafts) = EncryptedFile.load(LockedDrafts.self, LockedDrafts.file) else { return }
        if !hasDraft { draft = drafts.messageBox }
        if entryDraft == EntryDraft() { entryDraft = drafts.entry }
        if pageDrafts == PageDrafts() { pageDrafts = drafts.pages }
        EncryptedFile.delete(LockedDrafts.file)
    }

    /// "Erase everything" (Privacy, and Settings): signed out first, so nothing is synced back
    /// onto the device just erased; then the chat, everything stored, and the wake word's
    /// microphone, which must not go on listening for an account that is gone.
    func eraseEverything() {
        chronicles.disconnect()
        startOver()
        brain.recall.erase()
        store.eraseAll()
        brain.refreshHeadline()
        handsFree = false
        brain.conversationMode = false
        entryDraft = EntryDraft()
        pageDrafts = PageDrafts()
        #if os(macOS)
        WakeWordListener.shared.stop()
        #endif
        applyVoiceSettings()
    }

    /// The reminders' notifications, set again from the list as it is: on unlock and
    /// whenever Smith comes forward (earlier ones have fired, or notifications were only
    /// just allowed). Never while locked: the list is out of memory then, and an empty
    /// list would cancel every notification already set.
    func syncReminderNotifications() {
        Task { await ReminderNotifier.shared.readPermission() }
        guard chronicles.isUnlocked, store.loaded else { return }
        ReminderNotifier.shared.sync(store.reminders)
        syncDoseNotifications()
    }

    /// Doses not logged yet, as notifications for when each would count as missed: after
    /// each sync with Chronicles (a dose logged there takes its notification away).
    func syncDoseNotifications() {
        guard chronicles.isUnlocked, store.loaded else { return }
        ReminderNotifier.shared.syncDoses(brain.doseAlertsPossible ? store.snapshot.map { snapshot in DoseSchedule.upcoming(snapshot) } ?? [] : [])
    }

    /// One-time corrections to saved settings. Run at launch, and again if the saved
    /// settings could only be read later (a correction made to unloaded defaults is lost).
    private func migrateSettings() {
        guard store.loaded else { return }
        // Letters are signed with the assistant's own name (Smith) unless they choose another.
        // "Henry" was the old built-in name; an earlier clean-up missed some devices, so it
        // is cleared again once. A name they type in Settings after this stays.
        if !store.settings.lettersNameReset {
            store.updateSettings { settings in
                if settings.henry.name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Henry") == .orderedSame { settings.henry.name = "" }
                settings.lettersRenamed = true
                settings.lettersNameReset = true
            }
        }
        // Privacy is controlled from Chronicles now; Smith's old duplicates are cleared once
        if !store.settings.privacyFromChronicles {
            store.updateSettings { settings in
                settings.neverMentionTopics = []; settings.privateBills = []; settings.journalMode = .general
                settings.privacyFromChronicles = true
            }
        }
    }

    /// Where the weather is for. Chronicles' home city falls back to this
    /// device's location when Chronicles has none; a chosen city always wins.
    var weatherPlace: HomePlace? {
        let settings = store.settings
        switch settings.weatherSource {
        case .city: return settings.weatherCity ?? settings.chroniclesHome
        case .chronicles: return settings.chroniclesHome
        case .device: return nil
        }
    }

    /// Smith's voice: ElevenLabs when it's on with a key and a voice chosen, else Apple's.
    var smithSpeaker: VoiceIO.Speaker {
        let settings = store.settings
        if settings.useElevenLabs, let voiceID = settings.elevenSmithVoice, ElevenLabs.apiKey != nil { return .eleven(voice: voiceID, model: settings.elevenModel) }
        return .apple(settings.smithVoiceID)
    }

    /// The letters voice: letters aren't in a hurry, so the most expressive model.
    /// With no letters voice chosen, they're read in Smith's own voice.
    var henrySpeaker: VoiceIO.Speaker {
        let settings = store.settings
        if settings.useElevenLabs, let voiceID = settings.elevenHenryVoice ?? settings.elevenSmithVoice, ElevenLabs.apiKey != nil { return .eleven(voice: voiceID, model: .v4) }
        return .apple(settings.henryVoiceID ?? settings.smithVoiceID)
    }

    func applyVoiceSettings() {
        voice.smithVoice = smithSpeaker
        voice.rate = store.settings.speechRate
        voice.expression = store.settings.elevenExpression
        voice.pauseWait = VoiceIO.pause(store.settings.sendAfterPause)
        voice.useHeadsetMicrophone = store.settings.useHeadsetMicrophone
        APIKeys.setPreferChronicles(store.settings.useChroniclesAIKey)
        UserDefaults.standard.set(store.settings.fahrenheit, forKey: WeatherService.fahrenheitDefaultsKey)
    }

    /// On launch and whenever the app comes forward.
    func becameActive() async {
        // Started while the device was locked (Siri, say): the files can be read now
        store.loadIfNeeded()
        // Still not loaded with the device unlocked and in front: the saved data can't be opened here
        if !store.loaded, importMessage == nil {
            importMessage = "Smith can’t open what it saved on this device, so nothing new will be kept. To start afresh, use Settings → Erase everything."
        }
        brain.refreshHeadline()
        // (Mac ↔ iPad now share memories and letters through Chronicles; the local-network sync is retired)
        chronicles.checkAutoLock()
        await safety.refresh()
        if chronicles.isUnlocked { await chronicles.refresh() }
        syncReminderNotifications()
        await weather.refresh(fahrenheit: store.settings.fahrenheit)
        await syncAppleHealth()
    }

    /// Apple Health into Chronicles (iPad only; when they've turned it on and Smith is unlocked).
    func syncAppleHealth() async {
        guard appleHealth.isOn, chronicles.isUnlocked else { return }
        await appleHealth.sync(into: chronicles, medications: store.snapshot?.medications ?? [])
    }

    // MARK: talking

    /// One tap starts talking, hands-free: a pause sends what was said, and Smith listens
    /// again after each reply until nothing is said or "that's all".
    func orbTapped() {
        switch voice.state {
        case .speaking: voice.stopSpeaking(); talk()
        case .listening: voice.finishListening()
        case .idle:
            // Words from the mic are waiting in the box (edited or not): the tap
            // sends them, rather than starting to listen again
            if draftFromVoice, hasDraft { sendDraft() } else { talk() }
        }
    }

    private func talk() {
        guard chronicles.isUnlocked else { return }
        brain.conversationMode = true
        listenOnce()
    }

    /// Goes to a tab, with a screen opened on top of it if one is given; anything opened before
    /// on top is closed.
    func go(to destination: AppTab, route: Route? = nil) {
        tab = destination
        var path = NavigationPath()
        if let route { path.append(route) }
        navigationPath = path
        showMore = false
    }

    /// One of the older pages, opened: in the screens (the tab and screen that show it now) and
    /// in the Mac panel, which still shows the older pages. Use this rather than setting `page`.
    func navigate(to destination: Page) {
        page = destination
        switch destination {
        case .home, .today: go(to: .home)
        case .goals: go(to: .home, route: .goals)
        case .reminders: go(to: .home, route: .reminders)
        case .letters: go(to: .home, route: .letters)
        case .aboutMe: go(to: .more, route: .aiMemory(.summary))
        case .settings: go(to: .more)
        }
    }

    /// The box holds words that came from the microphone and haven't been sent yet.
    var draftFromVoice = false
    var hasDraft: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Clicked into the box while talking: the mic stops at once, and everything heard so far
    /// lands in the box (after anything already typed) to edit, then send or tap to finish.
    func releaseMicToBox() {
        guard voice.state == .listening else { return }
        let said = voice.partialTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        brain.conversationMode = false
        voice.cancelListening()
        guard !said.isEmpty else { return }
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = typed.isEmpty ? said : typed + " " + said
        draftFromVoice = true
    }

    /// Sends what's in the box.
    func sendDraft() {
        let message = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draftFromVoice = false
        guard !message.isEmpty else { return }
        draft = ""
        typed(message)
    }

    /// A conversation started by the wake word: after each reply Sam listens again by itself, so
    /// they can simply answer. Silence, a goodbye, typing or an interruption ends it.
    var handsFree = false

    /// Once the reply has been said, listen for their answer (hands-free conversations only).
    func listenForReplyIfHandsFree() {
        guard handsFree else { return }
        voice.whenDoneSpeaking { [weak self] in
            Task { @MainActor in
                guard let self, self.handsFree, self.voice.state == .idle else { return }
                self.listenOnce()
            }
        }
    }

    func listenOnce() {
        // Listening that can't happen ends the conversation: a hands-free one left "on" would
        // keep the wake word from ever listening again
        guard chronicles.isUnlocked else { endHandsFree(); return }
        Task {
            guard await voice.requestPermissions() else {
                endHandsFree()
                importMessage = voice.permissionProblem
                return
            }
            voice.listen { [weak self] text in
                Task { @MainActor in
                    guard let self else { return }
                    // Listening ended because something went wrong: say what, instead of going quiet
                    if let problem = self.voice.permissionProblem {
                        self.importMessage = problem
                        self.endHandsFree()
                    }
                    await self.heard(text)
                }
            }
            // Didn't start (no microphone, no on-device recognition): say why, and don't
            // leave the next thing they say headed for the typing box
            if voice.state != .listening { endHandsFree(); importMessage = voice.permissionProblem }
        }
    }

    /// The conversation by voice is over: nothing more is listened for by itself.
    private func endHandsFree() {
        brain.conversationMode = false
        handsFree = false
    }

    private func heard(_ text: String) async {
        let spoken = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else { brain.conversationMode = false; handsFree = false; return }
        if Self.isGoodbye(spoken) {
            brain.conversationMode = false
            handsFree = false
            await brain.endConversation()
            showChat = false
            return
        }
        // Wherever they are: the conversation goes on in view (the peek above the message bar) and
        // opens in full only when they open it
        await brain.send(spoken, spoken: true)
        // The microphone doesn't open again by itself after his reply: it waits for the
        // mic button or the orb, so it is on only when they choose. Started with the wake word:
        // it does, so they can simply answer
        brain.conversationMode = false
        listenForReplyIfHandsFree()
    }

    static func isGoodbye(_ text: String) -> Bool {
        let phrase = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        // Only on its own: "I think that's all I ate today" mustn't end the conversation
        return ["that's all", "that is all", "that's all for now", "goodbye", "bye smith", "goodbye smith",
                "thanks, that's all", "thank you, that's all", "thanks smith, that's all", "ok, that's all", "okay, that's all"].contains(phrase)
    }

    func typed(_ text: String) {
        guard chronicles.isUnlocked else { return }
        handsFree = false
        Task { await brain.send(text, spoken: false) }
    }

    /// Esc / Stop: stop listening (nothing is sent; what was heard stays in the typing
    /// box), stop speaking, and stop an answer in progress — your message comes back to the box.
    func stopAll() {
        // Stopped while they were talking: what was transcribed so far stays in the box,
        // after anything already typed there. It is theirs to edit, send or clear.
        let said = voice.state == .listening ? voice.partialTranscript.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let taken = brain.stop()
        if !said.isEmpty {
            let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            draft = typed.isEmpty ? said : typed + " " + said
            draftFromVoice = true
            return
        }
        // Stopped while Smith was answering or speaking: the message comes back to the
        // box, unless they've already started typing something else
        if let taken, draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft = taken }
    }

    /// Edit: your latest message, changed where it stands, replaces itself and
    /// Smith's answer to it, and is sent again.
    func resendLast(_ text: String) {
        brain.removeLastTurn()
        typed(text)
    }

    /// Delete: your latest message and Smith's answer, gone.
    func deleteLast() {
        brain.removeLastTurn()
        if brain.lines.isEmpty { showChat = false }
    }

    /// Start over: a clean chat, nothing kept from this one.
    func startOver() {
        brain.startOver()
        draft = ""
        showChat = false
    }

    var isBusy: Bool { voice.state != .idle || brain.isThinking }

    /// Back to the screen they were on, the conversation still going (Done ends it).
    func leaveConversationOpen() {
        showChat = false
        // Closing the chat saves it to Saved Chats (it stays open; later words bring the same entry up to date)
        Task { await brain.saveChatSoFar() }
    }

    func endConversation() {
        voice.stopSpeaking()
        Task { await brain.endConversation() }
        showChat = false
    }

    /// Off for now (4 December 2026), with the other assistant features: Smith is given no
    /// briefing tool, so there is nothing to brief with. Set back to `true` to bring it back.
    static let briefingAvailable = false

    func morningBriefing() {
        guard Self.briefingAvailable, chronicles.isUnlocked else { return }
        showChat = true
        Task { await brain.briefing() }
    }

    // MARK: importing

    func importFile(_ url: URL, allowOlder: Bool = false) {
        Task {
            do {
                let receipt = try await Importer.importFile(url, into: store, allowOlder: allowOlder)
                importMessage = "Imported: " + receipt.text
                pendingOlderImport = nil
                deleteSourceOffer = url
                brain.refreshHeadline()
            } catch Importer.ImportError.older {
                pendingOlderImport = url
            } catch {
                importMessage = error.localizedDescription
            }
        }
    }

    /// A file handed to Smith from outside (Finder, Files, another app). It replaces what
    /// Smith reads about the day, so it is never taken in on its own say-so: only once
    /// Smith is unlocked, and only after they say yes (`confirmOpenedFile`).
    func openURL(_ url: URL) {
        guard chronicles.isUnlocked else { importMessage = "Unlock Smith first, then open the file again."; return }
        guard url.pathExtension.lowercased() == "json" else {
            importMessage = "Smith can’t open that kind of file."
            return
        }
        fileToConfirm = url
    }

    /// A file opened from outside, waiting for a yes.
    var fileToConfirm: URL?

    func confirmOpenedFile() {
        guard let url = fileToConfirm else { return }
        fileToConfirm = nil
        importFile(url)
    }

    func deleteSource(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do { try FileManager.default.removeItem(at: url); importMessage = "Deleted the export file." }
        catch { importMessage = "Couldn't delete it. You can remove it in Files or Finder." }
        deleteSourceOffer = nil
    }
}


extension AppModel {
    /// Wake word with the request in the same breath: "Hey Smith, what's on today?"
    func typedSpoken(_ text: String) {
        guard chronicles.isUnlocked else { return }
        Task {
            await brain.send(text, spoken: true)
            listenForReplyIfHandsFree()
        }
    }
}


extension AppModel {
    /// Text only, or spoken replies. Muting stops whatever is being said.
    func setMuted(_ muted: Bool) {
        store.updateSettings { settings in settings.muted = muted }
        if muted { voice.stopSpeaking() }
    }
}
