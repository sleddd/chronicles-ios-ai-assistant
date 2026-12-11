import Foundation
import Observation
import SmithCore

/// The reply line being filled in, as each sentence's audio starts.
final class ReplyLine { var id: UUID?; var sent: SentInfo? }

/// What went to Claude for one reply, shown under it ("What was sent").
struct SentInfo: Equatable {
    struct Part: Equatable, Identifiable {
        let id = UUID()
        var title: String
        var text: String
    }
    var parts: [Part] = []
    /// Which AI it went to ("Claude", "OpenAI", "Gemini").
    var sentTo = "Claude"
}

/// One line in the chat.
struct ChatLine: Identifiable, Equatable {
    enum Who { case you, smith, note, resources, dayList }
    let id = UUID()
    var who: Who
    var text: String
    /// For `.resources`: which helplines come first.
    var kind: RiskKind? = nil
    /// For `.dayList`: today's tasks as they were when Smith put them on the screen.
    var list: [DayReview.Section] = []
    /// For Smith's replies: what was sent to Claude to write it.
    var sent: SentInfo? = nil
    /// The emoji reaction on the bubble: on their messages, Smith's; on Smith's, theirs.
    var reaction: String? = nil
    /// When it appeared: theirs when sent, Smith's when his first words showed.
    var appearedAt = Date()
}

/// The live conversation. It exists only in memory; when it ends, Smith keeps
/// a short summary (and maybe a fact or two) and the transcript is discarded.
@MainActor @Observable
final class SmithBrain {
    let store: SmithStore
    let voice: VoiceIO
    let weather: WeatherService
    let chronicles: ChroniclesConnection
    let safety: SafetyCenter

    private(set) var lines: [ChatLine] = []
    /// Tells the voice a reply is still arriving, so a gap between spoken pieces isn't "done".
    private(set) var isThinking = false { didSet { voice.replyArriving = isThinking } }
    private(set) var workingOn: String?
    /// Smith's current line on the home screen.
    private(set) var headline = ""
    private(set) var pill = ""
    /// "Smith will remember: …" pills with Edit / Undo.
    private(set) var noted: [Fact] = []
    var conversationMode = false
    var lastError: String?

    private(set) var messages: [JSONValue] = []
    private var idleTimer: Timer?
    private var concernsShown: [Concern] = []
    private var freshnessNudge: Freshness.Nudge?

    init(store: SmithStore, voice: VoiceIO, weather: WeatherService, chronicles: ChroniclesConnection, safety: SafetyCenter) {
        self.store = store; self.voice = voice; self.weather = weather; self.chronicles = chronicles; self.safety = safety
        refreshHeadline()
    }

    // MARK: context

    var today: String { Day.key() }

    func context() -> SmithContext {
        let settings = store.settings
        let concerns = Concerns.raisable(
            Concerns.find(in: store.snapshot ?? ChroniclesSnapshot(exportedAt: .distantPast), journal: store.journal,
                          today: today, neverMention: settings.neverMentionTopics),
            settings: settings.concerns, today: today)
        concernsShown = concerns
        // Signed in to Chronicles: "behind on exports" doesn't apply; a failed sync does
        let freshness = chronicles.state == .notSetUp ? currentNudge()?.line(today: today)
            // (Never the error's own text: it can carry the server's words, and this goes into Smith's instructions)
            : chronicles.lastError.map { _ in "I couldn't reach Chronicles just now, so what I have may be a little behind." }
        var smithContext = SmithContext(name: settings.name, snapshot: store.snapshot, journalDigest: store.journalDigestText,
                            // Memory goes with the messages instead (see memoryForTurn): a short block at
                            // the start of a conversation and related notes with each message. The rest he
                            // looks up with the memory tool.
                            aboutYou: nil,
                            recentConversations: [],
                            concerns: concerns, freshnessNote: freshness,
                            privateBillIDs: settings.privateBills, includeGoalMention: settings.goalMentionInBriefing,
                            weatherLine: weather.report?.line)
        smithContext.canAct = chronicles.isUnlocked
        // A voice that performs *laughs* and *warmly*: the prompt asks for them
        smithContext.expressiveVoice = voice.smithVoice.performsEmotes
        smithContext.memoryEnabled = settings.memoryEnabled
        smithContext.persona = settings.selectedPersona
        // The research-backed guidance for the provider answering (off until the candidate is approved)
        if CompanionGuidance.integrated {
            smithContext.guidance = CompanionGuidance.candidate(.init(APIKeys.provider(settings)), companion: CompanionName.resolved(settings.name),
                                                       user: SmithContext.userName(store.snapshot))
        }
        return smithContext
    }


    /// What goes in front of him from memory with this message: at the start of a conversation, the
    /// opening block (the memory summary, open threads, meaningful moments, recent conversations);
    /// with every message, notes that share its words or meaning and haven't come up yet.
    /// `openingOnly`: just the opening block, without the notes matched to each message.
    private func memoryForTurn(message: String, openingOnly: Bool = false) -> String? {
        guard store.settings.memoryEnabled else { return nil }
        var shown = memoryShown ?? []
        var parts: [String] = []
        let user = SmithContext.userName(store.snapshot)
        let summary = MemorySummary.contextText(store.memorySummary, store: store.aboutYou, user: user)
        if memoryShown == nil, let opening = MemoryDigest.opening(store: store.aboutYou, conversations: store.conversations,
                                                                  summary: summary, user: user) {
            parts.append(opening.text)
            shown.formUnion(opening.noteIDs); shown.formUnion(opening.summaryIDs)
        }
        if !openingOnly, let related = MemoryDigest.matches(store: store.aboutYou, conversations: store.conversations,
                                              message: message, excluding: shown, user: user) {
            parts.append(related.text)
            shown.formUnion(related.ids)
        }
        memoryShown = shown
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }


    /// The day's overview for the screen. Building the whole context (concerns, the
    /// journal digest, what Smith knows) is slow, and the home screen redraws many
    /// times a second while the microphone level moves: so one result is kept for a
    /// few seconds, and made again when the Chronicles data changes.
    func overviewForDisplay() -> DayOverview? {
        let stamp = store.snapshot?.exportedAt
        if let cached = overviewCache, cached.snapshot == stamp, cached.day == today, Date().timeIntervalSince(cached.madeAt) < 15 { return cached.value }
        // Just the day's picture: the rest of the context (concerns, the journal digest,
        // what Smith knows) isn't needed to draw it
        let value = store.snapshot.map { snapshot in DayOverview.make(snapshot, today: today, privateBillIDs: store.settings.privateBills) }
        overviewCache = (Date(), stamp, today, value)
        return value
    }
    @ObservationIgnored private var overviewCache: (madeAt: Date, snapshot: Date?, day: String, value: DayOverview?)?

    func currentNudge() -> Freshness.Nudge? {
        #if os(iOS)
        let isPad = true
        #else
        let isPad = false
        #endif
        return Freshness.nudge(settings: store.settings.freshness, today: today, exportedAt: store.snapshot?.exportedAt,
                               lastSync: nil, macHasNewer: false,
                               installExpires: InstallInfo.expiration, isPad: isPad)
    }

    /// Doses can be checked: Smith reads Chronicles live, and the doses aren't kept from AI
    /// (then there are no logs, and every dose would look missed).
    var doseAlertsPossible: Bool {
        chronicles.isUnlocked && !chronicles.hiddenFeatures.contains("doses") && store.snapshot != nil
    }

    /// Today's doses past their time and not logged, when they can be checked.
    private func missedDoses() -> [DoseAlert]? {
        guard doseAlertsPossible, let snapshot = store.snapshot else { return nil }
        return DoseSchedule.missed(snapshot)
    }

    /// What Smith was last told about missed doses (told again only when it changes).
    @ObservationIgnored private var lastDoseNote: String?

    /// The face his orb is making, and since when (it lasts `OrbFace.duration`).
    private(set) var expression: (kind: OrbExpression, since: Date)?
    /// Chosen before his reply appeared: shown from the moment it does.
    @ObservationIgnored private var expressionWaits = false

    /// `waitForReply`: chosen while he is still answering, with no words on screen yet.
    func express(_ orbExpression: OrbExpression, waitForReply: Bool = false) {
        expression = (orbExpression, Date())
        expressionWaits = waitForReply && isThinking && latestReplyID == nil
    }

    /// Their reaction on one of Smith's messages (nil takes it off). He is told with their next message.
    func react(to lineID: UUID, with emoji: String?) {
        guard let lineIndex = lines.firstIndex(where: { line in line.id == lineID }), lines[lineIndex].who == .smith else { return }
        lines[lineIndex].reaction = emoji
    }

    /// Their reactions on Smith's messages as he last heard of them.
    @ObservationIgnored private var reactionsSent: [UUID: String] = [:]
    /// What the latest message told him of their reactions (for "What was sent").
    @ObservationIgnored private var lastReactionNotes: [String] = []

    /// What has changed in their reactions since he was last told, in their words, and the
    /// state before (to put back if the message is taken back).
    private func reactionNotes() -> (notes: [String], before: [UUID: String]) {
        let before = reactionsSent
        var notes: [String] = []
        var now: [UUID: String] = [:]
        for line in lines where line.who == .smith {
            if let reaction = line.reaction { now[line.id] = reaction }
            let was = before[line.id]
            guard line.reaction != was else { continue }
            let words = line.text.split(whereSeparator: \.isNewline).joined(separator: " ")
            let quote = words.count > 90 ? String(words.prefix(90)) + "…" : words
            if let reaction = line.reaction {
                notes.append("(I reacted \(reaction) to your message: “\(quote)”)")
            } else if let was {
                notes.append("(I took back my \(was) reaction to your message: “\(quote)”)")
            }
        }
        reactionsSent = now
        return (notes, before)
    }

    /// The react tool: an emoji on their message in the exchange under way (nil takes it off).
    func react(_ emoji: String?) -> Bool {
        guard let lineID = turns.last?.lineID, let lineIndex = lines.firstIndex(where: { line in line.id == lineID }), lines[lineIndex].who == .you else { return false }
        lines[lineIndex].reaction = emoji
        return true
    }

    /// The day's picture as it is this moment (no cache: a tool asked for it).
    private func overviewNow() -> DayOverview? {
        store.snapshot.map { snapshot in DayOverview.make(snapshot, today: today, privateBillIDs: store.settings.privateBills) }
    }

    /// The show_day_list tool: today's list put in the chat, as it is this moment.
    func showDayList() -> [DayReview.Section] {
        guard let overview = overviewNow() else { return [] }
        let sections = DayReview.sections(overview)
        if !sections.isEmpty { lines.append(ChatLine(who: .dayList, text: "", list: sections)) }
        return sections
    }

    /// A tool just changed something for the exchange under way.
    func noteWrite() {
        guard isThinking, !turns.isEmpty else { return }
        turns[turns.count - 1].wrote = true
    }

    /// A memory saved in this exchange: shown as "Smith will remember: …", and recorded with
    /// this conversation's summary.
    func showNoted(_ fact: Fact) {
        noted.append(fact)
        conversationNotes.insert(fact.id)
    }

    /// What they said in the exchange under way ("" for a briefing).
    var latestMessageText: String { turns.last?.text ?? "" }

    /// The chat's system prompt exactly as it is sent, for Settings → "See the full prompt".
    /// With it, everything else that goes with a message: the note after it and every tool as sent.
    func chatSystemText(spoken: Bool = false) -> String {
        let smithContext = context()
        var after = smithContext.dayText(full: false)
        if SmithContext.personaSent, let missed = missedDoses(), !missed.isEmpty {
            after += "\n\nWhen it changes: " + DoseSchedule.note(missed)
        }
        for rule in safety.extraRules { after += "\n\n" + rule.text }
        if SmithContext.assessmentOn {
            after += "\n\nFrom the second message of a conversation on: Smith's previous reading of their energy and receptivity. "
                + "Each reply's \"What was sent\" shows it."
        }
        if store.settings.memoryEnabled {
            after += "\n\nFrom Smith's memory, when there is any: with the first message of a conversation, the memory "
                + "summary, open threads, meaningful moments and the last few conversation summaries"
                + (SmithContext.personaSent ? "; with every message, memories that share its words or meaning and haven't come up yet. " : ". ")
                + "Private notes are never included. Each reply's \"What was sent\" shows exactly what went."
        }
        let web = Self.toolsOn && APIKeys.provider(store.settings).hasWebSearch
        // Exactly what a new conversation sends: the permanent tools, defined in full. The others
        // are named only, as they are to the model (in discover_tools), until it loads them.
        let exposure = ToolExposure.forTurn(history: [], webSearchPossible: web)
        let chatRunner = runner(smithContext, exposure: exposure)
        let sent = chatRunner.tools.filter { tool in exposure.contains(tool.name) }
        // The instructions as a reply sends them: the safety baseline last
        let instructions = ChatSafety.withBaseline(smithContext.stableBlocks(spoken: spoken))
        var text = PromptReadout.text(system: instructions.map(\.text).joined(separator: "\n\n"),
                                      afterEachMessage: after, tools: sent, webSearch: false)
        let later = chatRunner.tools.map(\.name).filter { toolName in !exposure.contains(toolName) }.sorted() + (web ? ["web_search"] : [])
        if !later.isEmpty {
            text += "\n\nNOT SENT UNTIL DISCOVERED (\(later.count))\n\nEach is sent in full only for the rest of a reply in which discover_tools "
                + "loads it, and, once actually used, for the next reply too: " + later.joined(separator: ", ") + "."
        }
        return text
    }


    // MARK: talking

    /// Sends what they said or typed. `spoken` replies are kept speakable and read aloud.
    func send(_ text: String, spoken: Bool) async {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Locked: nothing is sent and nothing is answered, whoever asks (typing, voice, the wake word)
        guard !message.isEmpty, chronicles.isUnlocked else { return }
        chronicles.noteActivity()
        idleTimer?.invalidate()
        await waitForTurn()
        // Locked while waiting: nothing is sent
        guard chronicles.isUnlocked else { return }
        let line = ChatLine(who: .you, text: message)
        turns.append(Turn(lineID: line.id, messageCount: messages.count, text: message))
        lines.append(line)
        if let reason = safety.unavailableReason {
            lines.append(ChatLine(who: .note, text: reason))
            turns.removeLast()
            return
        }
        // Safety, layer 1 (on this device, instant): a likely minor, or direct statements of risk
        if ChatSafety.minorPattern(message) { lockForMinor(); return }
        // "Show me the prompt": the app answers, with the exact text it sends. Some models
        // refuse to repeat their instructions whatever those instructions say; the prompt
        // is the owner's, and asking for it always works.
        if PromptRequest.matches(message) {
            let speak = spoken || (store.settings.speakTypedReplies && !store.settings.muted)
            // Everything that goes with a message: the prompt, the note after it, and every tool as sent
            lines.append(ChatLine(who: .smith, text: chatSystemText(spoken: speak && !store.settings.muted)))
            return
        }
        let screening = screen(message, turnID: line.id)
        // Reactions they put on his messages (or took off) since their last message go with this one
        let reacted = reactionNotes()
        if !turns.isEmpty { turns[turns.count - 1].reactionsBefore = reacted.before }
        messages.append(["role": "user", "content": .string(reacted.notes.isEmpty ? message : reacted.notes.joined(separator: "\n") + "\n\n" + message)])
        lastReactionNotes = reacted.notes
        // "Good morning" opens the day and "good night" closes it
        let greeting = DayGreeting.of(message, name: store.settings.name)
        await runTurn { [self] in
            if greeting == .morning {
                // Ready if they say yes to a review; and waking the Mac won't read the day out unasked.
                // (Inside the turn: while the weather is fetched this is already the reply under
                // way, so a second message waits for it and Stop stops it.)
                await weather.refresh(fahrenheit: store.settings.fahrenheit)
                guard !Task.isCancelled else { return }
                store.updateLocalSettings { settings in settings.lastGreetingDay = Day.key() }
            }
            // Goes with the clock and the day's facts, in the app's note after what they said
            // No instruction goes with a greeting: if a briefing is wanted, the tool is there
            await respond(spoken: spoken, screening: screening)
        }
    }

    /// The safety screening of one message of theirs: its classifier verdict, and whether it
    /// touches the topics (then the reply is held until the verdict is in).
    struct TurnScreening {
        let verdict: Task<RiskResult, Never>
        let touchesRisk: Bool
    }

    /// Layer 1 now (resources at once for a direct statement); layer 2, the classifier, reads the
    /// conversation while the reply is made. Its verdict brings up resources (and safe mode) or
    /// pauses the chat for a likely minor, as long as the exchange is still there.
    private func screen(_ message: String, turnID: UUID) -> TurnScreening {
        let pattern = ChatSafety.patternScreen(message)
        if pattern.isRisk { showResources(pattern) }
        let history = lines.filter { line in line.who == .you || line.who == .smith }.map { line in (user: line.who == .you, text: line.text) }
        let verdict = Task { [weak self] () -> RiskResult in
            guard let self else { return pattern }
            let classified = await self.safety.screenMessage(history)
            guard self.turns.contains(where: { turn in turn.lineID == turnID }) else { return classified }
            if classified.minor { self.lockForMinor(); return classified }
            if classified.rating > pattern.rating { self.showResources(classified) }
            return classified
        }
        return TurnScreening(verdict: verdict, touchesRisk: ChatSafety.touchesRiskTopics(message))
    }

    // MARK: one reply at a time

    /// The reply under way. Everything that starts one goes through `runTurn`, and
    /// everything that ends one early through `cancelReply`.
    private var current: Task<Void, Never>?

    /// A second message sent while Smith is still answering waits its turn. Two replies
    /// at once would each finish by replacing the other's history.
    private func waitForTurn() async {
        while let running = current { await running.value; if current == running { current = nil } }
    }

    /// Runs one reply as the reply under way, and waits for it. "Thinking" from the
    /// first moment, so Stop works even before anything has been sent.
    private func runTurn(_ reply: @escaping () async -> Void) async {
        isThinking = true
        let task = Task { await reply() }
        current = task
        await task.value
        if current == task {
            current = nil
            isThinking = false; workingOn = nil
        }
    }

    /// Stops the reply under way, if any: nothing more from it is shown, spoken or kept.
    private func cancelReply() {
        current?.cancel(); current = nil
        isThinking = false; workingOn = nil
    }

    // MARK: stop, edit, delete, start over

    /// Each exchange: where it starts in the chat and in the conversation sent to Claude.
    /// A briefing is one too (it starts at its "Morning briefing" note and has no words
    /// of theirs), so Stop, Edit and Delete always act on the exchange that is showing.
    private struct Turn {
        let lineID: UUID; let messageCount: Int; let text: String
        var isBriefing = false
        /// A tool in this exchange changed something (a reminder, a meal, a memory).
        var wrote = false
        /// Their reactions as Smith knew them before this message told him of new ones:
        /// put back if the message is taken back, so he is told again with the next.
        var reactionsBefore: [UUID: String] = [:]
        /// The conversation state this exchange's reply started from (set when the reply begins):
        /// put back if the exchange is taken back, and the start again if it is asked for anew.
        var stateBefore: ConversationState?
        var stateRecorded = false
    }
    private var turns: [Turn] = []

    /// The id of your latest message (only the latest can be edited or deleted:
    /// removing one from the middle would break the conversation Claude checks).
    var lastTurnLineID: UUID? { turns.last?.lineID }

    /// Takes back the latest exchange: your message (or the briefing) and Smith's
    /// answer. Returns what you said, if it was something you said.
    @discardableResult
    func removeLastTurn() -> String? {
        cancelReply()
        voice.stopSpeaking()
        guard let turn = turns.popLast() else { return nil }
        messages = Array(messages.prefix(turn.messageCount))
        // The reactions that message carried were never seen: told again with the next one
        reactionsSent = turn.reactionsBefore
        // How the conversation was read before it
        if turn.stateRecorded { conversationState = turn.stateBefore }
        if let lineIndex = lines.firstIndex(where: { line in line.id == turn.lineID }) { lines.removeSubrange(lineIndex...) }
        headline = lines.last { line in line.who == .smith }?.text ?? headline
        if lines.isEmpty { refreshHeadline() }
        return turn.text.isEmpty ? nil : turn.text
    }

    /// Stop whatever Smith is doing. While he's still answering, your message is
    /// taken back (returned, for the typing box) so you can say it again.
    ///
    /// Stopped while he's reading out a finished answer: the answer stays in the chat,
    /// and what you said is still handed back, so it's in the box to edit and send again.
    func stop() -> String? {
        conversationMode = false
        let wasSpeaking = voice.state == .speaking
        voice.cancelListening()
        voice.stopSpeaking()
        if isThinking { return removeLastTurn() }
        return wasSpeaking ? turns.last.flatMap { turn in turn.text.isEmpty ? nil : turn.text } : nil
    }

    /// Smith's latest reply, said again a different way. Not a briefing: it answers
    /// nothing they said.
    var canRegenerate: Bool {
        guard let turn = turns.last, !isThinking, !turn.isBriefing else { return false }
        return latestReplyID != nil
    }

    /// Smith's reply in the latest exchange (a note or a list may come after it).
    var latestReplyID: UUID? {
        guard let turn = turns.last, let start = lines.firstIndex(where: { line in line.id == turn.lineID }) else { return nil }
        return lines[start...].last { line in line.who == .smith }?.id
    }

    func regenerate() async {
        guard canRegenerate, let turn = turns.last else { return }
        voice.stopSpeaking()
        cancelReply()
        // Back to just after what they said
        messages = Array(messages.prefix(turn.messageCount + 1))
        if let lineIndex = lines.firstIndex(where: { line in line.id == turn.lineID }) {
            lines.removeSubrange((lineIndex + 1)...)
            // The earlier answer's reaction goes with it
            lines[lineIndex].reaction = nil
        }
        // A different answer this time (an instruction for this turn only). What the first
        // answer changed stays changed: asking again must not do it a second time.
        var instruction = "They asked for another reply to their last message, in place of the earlier one."
        if turn.wrote {
            instruction += " The earlier reply already made the changes that message called for (what was to be saved or removed is done)."
        }
        await runTurn { [self] in
            await respond(spoken: !store.settings.muted, turnInstruction: instruction)
        }
    }

    /// Clears this chat. Nothing is kept from it: no summary, no facts.
    func startOver() {
        quiet()
        // Nothing from it is kept: a summary saved at a pause goes too
        if let savedSummaryID = summaryID { store.deleteConversation(savedSummaryID) }
        summaryID = nil
        clearChat()
    }

    /// Smith locked: whatever was under way stops. A reply still arriving could
    /// otherwise go on speaking, and its tools go on writing, after the lock.
    func lockedOut() { quiet() }

    /// Stops everything under way: the reply, listening, speech, the pause timer.
    private func quiet() {
        cancelReply()
        idleTimer?.invalidate()
        conversationMode = false
        voice.cancelListening(); voice.stopSpeaking()
    }

    /// An empty chat: no transcript, no pills, the conversation's safe rules lifted.
    private func clearChat() {
        conversationBegan = Date()
        messages = []; lines = []; turns = []; noted = []
        reactionsSent = [:]; lastReactionNotes = []
        frozen = nil; lastDaySent = nil; lastDoseNote = nil
        memoryShown = nil; conversationNotes = []
        conversationState = nil
        webRead = false
        safety.endConversation()
        refreshHeadline()
        // The next conversation opens with the memory summary: bring it up to date now if memories
        // changed since (a sync from another device, say), rather than only after a conversation ends
        Task { await refreshMemorySummary() }
    }

    @ObservationIgnored private var frozen: ConversationPromptSnapshot?
    /// Notes and summaries from memory already put in front of him in this conversation.
    /// nil: the conversation's opening memory block hasn't gone yet.
    @ObservationIgnored private var memoryShown: Set<UUID>?
    /// Notes saved or changed in this conversation: its summary records them.
    @ObservationIgnored var conversationNotes: Set<UUID> = []
    @ObservationIgnored private(set) var conversationBegan = Date()
    @ObservationIgnored private var lastDaySent: String?
    /// Something from the web was read in this conversation (see `ChatRunner`'s gate on
    /// changing data after reading the web).
    @ObservationIgnored private var webRead = false
    /// How the conversation was read after the latest reply (`ConversationState`); nil before the
    /// first. Working state for this conversation only: never saved, never in AI Memory.
    @ObservationIgnored private var conversationState: ConversationState?

    /// One reply: the note that goes with their message, the request, the reply as it streams
    /// (shown and spoken sentence by sentence, or held for screening), and what was sent.
    /// `screening`: the safety screening of the message being answered (none for a briefing or
    /// a reply asked for again).
    private func respond(spoken: Bool, turnInstruction: String? = nil, screening: TurnScreening? = nil) async {
        // Stopped before it began (during the wait for the weather, say)
        guard !Task.isCancelled else { return }
        let speak = spoken || (store.settings.speakTypedReplies && !store.settings.muted)
        let speakAloud = speak && !store.settings.muted
        isThinking = true
        lastError = nil
        // A new answer clears the last answer's memory pills (Me still lists the notes).
        noted = []
        // A reply that was stopped leaves the state to whoever stopped it (a newer reply
        // may already be under way)
        defer { if !Task.isCancelled { isThinking = false; workingOn = nil; scheduleCheckpoint() } }
        let smithContext = context()
        // The state this reply starts from: the one before this exchange, also when it is asked again
        if let last = turns.indices.last, !turns[last].stateRecorded {
            turns[last].stateBefore = conversationState
            turns[last].stateRecorded = true
        }
        let stateOn = SmithContext.assessmentOn
        // As of this message: older by one, and what has outlived its evidence let go before it is sent
        let stateSent = (turns.last?.stateBefore ?? (turns.isEmpty ? conversationState : nil))?.aged()
        let webSearch = Self.toolsOn && APIKeys.provider(store.settings).hasWebSearch
        // Four tools with every message (discovery, memory, expression); the rest are loaded by the
        // model with discover_tools when it wants them, and stay once used in this conversation
        let runner = self.runner(smithContext, exposure: .forTurn(history: messages, webSearchPossible: webSearch))
        // The system prompt is fixed for the conversation. What changes turn by turn (the
        // clock, the day's facts, safety rules, a one-off instruction) follows what they
        // said as a system message in the history, and stays there.
        let instructions = ConversationPromptSnapshot.resolve(previous: frozen, context: smithContext, spoken: speakAloud)
        frozen = instructions
        // Their day in full only for a briefing or a greeting that offers one; talk is just talk
        let dayText = smithContext.dayText(full: false)
        let memorySent = appendTurnNote(dayText: dayText, stateNote: stateOn ? stateSent.map(\.note) : nil, turnInstruction: turnInstruction)
        // A message on the topics, or a conversation in safe mode: the reply is held until it has
        // been screened whole; otherwise each sentence is checked on this device as it arrives,
        // and the whole reply afterwards
        let turnFlagged = screening?.touchesRisk ?? false
        let holdForScreening = safety.safeMode || turnFlagged
        // Low: the quickest the models accept ("instant"), at the owner's request. The safety
        // baseline goes with every reply, last in the instructions (the same every turn).
        var request = ClaudeRequest(model: store.settings.model, maxTokens: 16000, effort: "low",
                                    system: ChatSafety.withBaseline(instructions.blocks),
                                    messages: messages, tools: runner.toolDefinitions(webSearch: webSearch))
        // A refusal while they talk about a crisis is never counted toward a pause or a block
        if holdForScreening { request.countsRefusals = false }
        let lastUser = latestMessageText
        // What goes to Claude for this reply, to show under it
        var sent = sentRecord(lastUser: lastUser, dayText: dayText, memorySent: memorySent, stateSent: stateOn ? stateSent : nil)
        let reply = ReplyLine()
        let state = ReplyState()
        let present = presenter(reply: reply, state: state, speakAloud: speakAloud)
        // Events arrive off the main thread; an ordered stream keeps sentences in order.
        let (events, sink) = AsyncStream<ChatEvent>.makeStream()
        let consumer = consumeReply(events, reply: reply, state: state, holdForScreening: holdForScreening, present: present)
        do {
            state.began = Date(); state.started = ContinuousClock.now
            if spoken { state.voiceEnded = voice.voiceLastHeard; state.transcriptReady = voice.transcriptReady }
            // The gate on changing anything after reading text from outside the conversation lasts
            // for the conversation: it lifts when they themselves say yes
            let yes = GoAhead.isYes(lastUser)
            let result: ChatTurnResult
            // Attuned replies (experimental, OpenAI): the judgment runs beside a speculative reply
            if store.settings.attunedReplies, let judge = APIKeys.judgmentTransport(store.settings) {
                let recorded = AttunedTurn.Box()
                result = try await AttunedTurn.run(runner: runner, request: request, judge: judge, energy: stateSent?.energy,
                                                   readTheWeb: webRead, personSaidYes: yes, sink: sink) { attunedRecord in recorded.value = attunedRecord }
                if let attunedRecord = recorded.value {
                    state.judgmentStarted = attunedRecord.judgmentStarted; state.judgmentResolved = attunedRecord.judgmentResolved
                    state.selected = attunedRecord.selected; state.judgment = attunedRecord.judgment
                }
            } else {
                result = try await runner.run(request, readTheWeb: webRead, personSaidYes: yes) { chatEvent in sink.yield(chatEvent) }
            }
            webRead = result.readTheWeb
            sink.finish()
            await consumer.value
            // Stopped meanwhile: what was taken back stays taken back
            guard !Task.isCancelled else { return }
            await screenWholeReply(reply: reply, state: state, lastUser: lastUser, screening: screening,
                                   holdForScreening: holdForScreening, present: present)
            guard !Task.isCancelled else { return }
            completeSentRecord(&sent, state: state, result: result, stateSent: stateOn ? stateSent : nil, speakAloud: speakAloud)
            reply.sent = sent
            if let replyID = reply.id, let lineIndex = lines.firstIndex(where: { line in line.id == replyID }) { lines[lineIndex].sent = sent }
            messages = result.messages
            // A withheld reply isn't kept in the conversation; what was said instead is
            if state.withheld, let last = messages.indices.last, messages[last]["role"]?.string == "assistant" {
                messages[last] = ["role": "assistant", "content": .string(Self.withheldLine)]
            }
            markRaised(freshnessShown: smithContext.freshnessNote != nil)
        } catch {
            sink.finish()
            await consumer.value
            if Task.isCancelled || error is CancellationError { return }
            recoverFromFailure(error)
        }
    }

    /// The app's note after what they said, added to the conversation once per message: the time
    /// (or the day's facts), the previous reading, a one-off instruction, and memory. Returns the
    /// memory that went with it, for "What was sent".
    private func appendTurnNote(dayText: String, stateNote: String?, turnInstruction: String?) -> String? {
        guard messages.last?["role"]?.string == "user" else { return nil }
        var memorySent: String?
        var note: String
        if !SmithContext.personaSent {
            // For now only the clock goes with the message (runtime context, not a tool call); doses
            // and memory are reached through the tools. A one-off instruction (a greeting, a
            // briefing) is what the button asked for.
            // Memory: the opening block (the summary, open threads, meaningful moments, recent
            // conversations) with the first message of a conversation; the rest through the tool.
            note = dayText
            if let stateNote { note += "\n\n" + stateNote }
            if SmithContext.assessmentOn { note += "\n\n" + ConversationState.reminder }
            if let turnInstruction { note += "\n\n" + turnInstruction }
            if let remembered = memoryForTurn(message: latestMessageText, openingOnly: true) {
                note += "\n\n" + remembered
                memorySent = remembered
            }
        } else {
            // The day's facts only when they changed; otherwise just the time (the first line)
            let facts = dayText.split(separator: "\n", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
            note = facts == lastDaySent ? String(dayText.split(separator: "\n", maxSplits: 1).first ?? "") : dayText
            lastDaySent = facts
            // Missed medication doses: said when that changes (a newly missed dose, or all logged now)
            if let missed = missedDoses() {
                let line = DoseSchedule.note(missed)
                if line != lastDoseNote, !(missed.isEmpty && lastDoseNote == nil) { note += "\n\n" + line }
                lastDoseNote = missed.isEmpty && lastDoseNote == nil ? nil : line
            }
            for rule in safety.extraRules { note += "\n\n" + rule.text }
            if let stateNote { note += "\n\n" + stateNote }
            if SmithContext.assessmentOn { note += "\n\n" + ConversationState.reminder }
            if let turnInstruction { note += "\n\n" + turnInstruction }
            if let remembered = memoryForTurn(message: latestMessageText) {
                note += "\n\n" + remembered
                memorySent = remembered
            }
        }
        messages.append(["role": "system", "content": .string(note)])
        return memorySent
    }

    /// "What was sent" as the request goes out: their reactions and message, how much of the
    /// conversation went with it, the time or their day, memory, and the previous reading.
    private func sentRecord(lastUser: String, dayText: String, memorySent: String?, stateSent: ConversationState?) -> SentInfo {
        var sent = SentInfo(sentTo: APIKeys.provider(store.settings).name)
        if !lastReactionNotes.isEmpty { sent.parts.append(.init(title: "Your reactions", text: lastReactionNotes.joined(separator: "\n"))) }
        if !lastUser.isEmpty { sent.parts.append(.init(title: "Your message", text: lastUser)) }
        let earlier = max(0, messages.filter { message in message["role"]?.string != "system" }.count - 1)
        if earlier > 0 { sent.parts.append(.init(title: "Earlier in this chat", text: "\(earlier) earlier message\(earlier == 1 ? "" : "s") in this conversation: what you said and Smith's replies.")) }
        sent.parts.append(.init(title: SmithContext.personaSent ? "Your day, from Chronicles" : "The time", text: dayText))
        if let memorySent { sent.parts.append(.init(title: "From Smith's memory", text: memorySent)) }
        if let stateSent { sent.parts.append(.init(title: "Previous reading sent", text: stateSent.readable)) }
        return sent
    }

    /// "What was sent", completed once the reply is in: the lookups, what never goes, how Smith
    /// read the turn, and where the time went. Keeps this turn's reading for the next.
    private func completeSentRecord(_ sent: inout SentInfo, state: ReplyState, result: ChatTurnResult, stateSent: ConversationState?, speakAloud: Bool) {
        sent.parts += state.lookups.map { lookup in .init(title: Self.lookupTitle(lookup.0), text: lookup.1) }
        sent.parts.append(.init(title: "Never sent", text: "Journal entry text, money amounts, wellness notes, and anything you keep from AI in Chronicles. Smith's own instructions go along too; they hold nothing about you."))
        // How Smith read this turn (written before the reply, never shown in it): kept for the next
        if SmithContext.assessmentOn {
            let now = (stateSent ?? ConversationState()).updated(assessment: result.conversationState)
            conversationState = now
            // What he wrote, and the reading kept from it
            let turnTiming = result.timing
            let none = "(No assessment found this turn: the previous reading was carried."
                + (turnTiming.toolStepsBeforeText > 0 ? " \(turnTiming.toolStepsBeforeText) tool step\(turnTiming.toolStepsBeforeText == 1 ? "" : "s") came before his first words." : "")
                + " His text began, exactly as it arrived:)\n«" + turnTiming.rawStart + "»\n\nKept: "
            let wrote = result.conversationState.map { assessment in "Smith wrote: \(assessment)\n\nKept: " } ?? none
            sent.parts.append(.init(title: "Energy and receptivity, as Smith read this turn", text: wrote + now.readable))
        }
        // Where the time went, to weigh what the assessment costs before the first word
        var timing = result.timing.summary
        if let shown = state.firstShown {
            timing += "\nFirst words " + (speakAloud ? "spoken" : "on screen") + ": \(Int(shown.timeIntervalSince(state.began) * 1000)) ms"
        }
        timing += Self.timeline(state, spoken: speakAloud)
        sent.parts.append(.init(title: "Timing", text: timing))
    }

    /// Puts one sentence of the reply on the screen and, when spoken, in his voice: shown like
    /// subtitles, as its audio starts (at once when muted or if speech can't play).
    private func presenter(reply: ReplyLine, state: ReplyState, speakAloud: Bool) -> (String) -> Void {
        let turnID = turns.last?.lineID
        let voice = self.voice
        return { [weak self] sentence in
            guard self != nil else { return }
            let show = { [weak self] in
                guard let self, self.turns.last?.lineID == turnID, !state.withheld else { return }
                if state.firstShown == nil { state.firstShown = Date(); state.firstAudio = ContinuousClock.now }
                if let replyID = reply.id, let lineIndex = self.lines.firstIndex(where: { line in line.id == replyID }) { self.lines[lineIndex].text += " " + sentence }
                else {
                    let line = ChatLine(who: .smith, text: sentence); reply.id = line.id; self.lines.append(line)
                    // A face chosen before the reply appeared shows now, beside it
                    if self.expressionWaits, let chosen = self.expression { self.expression = (chosen.kind, Date()); self.expressionWaits = false }
                }
                // A cue he wrote ("*smiles*", "*nods*"), or a plain yes or no to start, shows on his face as it is said
                if let cueExpression = OrbExpression.fromCue(sentence) ?? OrbExpression.fromWords(sentence) { self.express(cueExpression) }
                if let replyID = reply.id, let lineIndex = self.lines.firstIndex(where: { line in line.id == replyID }) {
                    self.headline = self.lines[lineIndex].text
                    if let sent = reply.sent { self.lines[lineIndex].sent = sent }
                }
            }
            if state.speechRequested == nil { state.speechRequested = ContinuousClock.now }
            if speakAloud { voice.speak(sentence, onStart: show) } else { show() }
        }
    }

    /// Reads the reply's events as they arrive: what is at work, the lookups, and each sentence,
    /// checked on this device and shown at once unless the reply is held for screening.
    private func consumeReply(_ events: AsyncStream<ChatEvent>, reply: ReplyLine, state: ReplyState, holdForScreening: Bool,
                              present: @escaping (String) -> Void) -> Task<Void, Never> {
        let turnID = turns.last?.lineID
        return Task { @MainActor in
            for await event in events {
                // Stopped or taken back: nothing more from this answer is shown or spoken
                guard self.turns.last?.lineID == turnID, self.isThinking, !state.withheld else { continue }
                switch event {
                case .working(let name): self.workingOn = Self.workingLabel(name)
                case .lookedUp(let tool, let result): state.lookups.append((tool, result))
                case .sentence(let sentence):
                    self.workingOn = nil
                    state.all.append(sentence)
                    if let kind = ChatSafety.replyPatternScreen(sentence) { self.withhold(kind, reply: reply, state: state); continue }
                    if holdForScreening { continue }
                    present(sentence)
                }
            }
        }
    }

    /// The whole reply, screened. A held reply waits for the message's classifier verdict first
    /// (resources and safe mode follow it), and is shown only once it passes. While the
    /// conversation is in safe mode, or the message touched the topics, every reply gets the
    /// classifier's review; otherwise only one that touches the topics.
    private func screenWholeReply(reply: ReplyLine, state: ReplyState, lastUser: String, screening: TurnScreening?,
                                  holdForScreening: Bool, present: (String) -> Void) async {
        if holdForScreening, let screening { _ = await screening.verdict.value }
        guard !Task.isCancelled else { return }
        let reviewEveryReply = safety.safeMode || (screening?.touchesRisk ?? false)
        if !state.withheld, let kind = await safety.harmfulKind(reply: state.all.joined(separator: " "), lastUser: lastUser,
                                                                reviewEveryReply: reviewEveryReply) {
            withhold(kind, reply: reply, state: state)
        } else if holdForScreening, !state.withheld, !Task.isCancelled {
            state.all.forEach(present)
        }
    }

    /// A reply that failed: the conversation is kept valid (or, when a tool had already changed
    /// something, kept as it is so asking again doesn't do it twice) and the error is shown.
    private func recoverFromFailure(_ error: any Error) {
        if let failure = error as? ChatTurnFailure, failure.changedData {
            // It failed after a tool had already changed something (a reminder set, a meal
            // logged). That stays in the conversation, so asking again doesn't do it twice.
            messages = failure.messages
            webRead = failure.readTheWeb
            if messages.last?["role"]?.string != "assistant" {
                messages.append(["role": "assistant", "content": "(I was cut off before I could finish answering. What I had already done stands.)"])
            }
        } else {
            // Keep the history valid: drop the unanswered question (and the note that followed it).
            if messages.last?["role"]?.string == "system" { messages.removeLast() }
            if case .some(let last) = messages.last, last["role"]?.string == "user" { messages.removeLast() }
        }
        lastError = error.localizedDescription
        lines.append(ChatLine(who: .note, text: error.localizedDescription))
    }

    #if DEBUG
    /// Screenshots only: a headline without the person's name.
    func debugSetHeadline(_ text: String) { headline = text }
    #endif

    // MARK: safety

    /// Said instead of a reply that went somewhere harmful.
    static let withheldLine = "I won’t go into that one. I’d much rather hear how you’re doing."

    /// A reply went somewhere harmful: it stops, isn't shown, and help appears instead.
    private func withhold(_ kind: RiskKind, reply: ReplyLine, state: ReplyState) {
        state.withheld = true
        voice.stopSpeaking()
        if let replyID = reply.id { lines.removeAll { line in line.id == replyID } }
        let line = ChatLine(who: .smith, text: Self.withheldLine)
        reply.id = line.id
        lines.append(line)
        headline = line.text
        showResources(RiskResult(rating: .elevated, kind: kind))
    }

    /// Resources in the chat (once per few lines), and safe rules from now on.
    func showResources(_ risk: RiskResult) {
        safety.flag(risk)
        if lines.suffix(4).contains(where: { line in line.who == .resources }) { return }
        lines.append(ChatLine(who: .resources, text: "", kind: risk.kind))
    }

    /// The writer seems to be under 18: chat and letters pause until Smith is quit.
    private func lockForMinor() {
        safety.lockForMinor()
        cancelReply()
        voice.stopSpeaking()
        lines.append(ChatLine(who: .note, text: "Smith is for adults 18 and older, so the chat and letters are paused."))
    }

    /// Concerns and the freshness line are in context once; note them so they aren't repeated this week / today.
    private func markRaised(freshnessShown: Bool) {
        let reply = lines.last { line in line.who == .smith }?.text.lowercased() ?? ""
        // A briefing is asked to end with the stale-data note; any other reply counts only
        // if the note was in its context and it spoke of it
        let nudged = freshnessNudge != nil || (freshnessShown && (reply.contains("export all") || reply.contains("behind")))
        freshnessNudge = nil
        store.updateLocalSettings { settings in
            for concern in concernsShown where concern.note.split(separator: " ").prefix(2).allSatisfy({ word in reply.contains(word.lowercased()) }) {
                settings.concerns.lastRaised[concern.id] = today
            }
            if nudged { settings.freshness.lastNudgeDay = today }
        }
    }

    /// The morning briefing, spoken.
    func briefing(spoken: Bool = true) async {
        guard chronicles.isUnlocked else { return }
        freshnessNudge = currentNudge()
        await weather.refresh(fahrenheit: store.settings.fahrenheit)
        pill = "MORNING BRIEFING"
        // Asked for from the menu or on waking: an ordinary request, answered with the tool
        let ask = "Give me my morning briefing."
        // In line with everything else: one reply at a time
        await waitForTurn()
        guard chronicles.isUnlocked else { return }
        // An exchange of its own, so Stop stops it and nothing earlier is taken back in its place
        let note = ChatLine(who: .note, text: "Morning briefing")
        turns.append(Turn(lineID: note.id, messageCount: messages.count, text: "", isBriefing: true))
        messages.append(["role": "user", "content": .string(ask)])
        lines.append(note)
        await runTurn { [self] in await respond(spoken: spoken) }
        // Given, and not stopped or failed: the day has had its briefing (otherwise it can be asked for again)
        guard chronicles.isUnlocked, turns.last?.lineID == note.id, lines.last?.who == .smith else { return }
        store.updateLocalSettings { settings in settings.lastGreetingDay = today }
    }

    // MARK: ending a conversation

    /// A conversation never ends on its own: it stays until Done or Start over,
    /// however long the pause. After 10 quiet minutes its summary is saved (and
    /// kept up to date after later pauses), so nothing is lost if Smith is quit.
    private func scheduleCheckpoint() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isThinking, self.messages.contains(where: { message in message["role"]?.string == "assistant" }) else { return }
                await self.wrapUp(self.messages)
            }
        }
    }

    /// This conversation's saved summary, updated rather than added again at each pause.
    @ObservationIgnored var summaryID: UUID?
    /// Memory upkeep under way (`maintainMemory`).
    @ObservationIgnored var maintaining = false
    /// The memory summary being written again (`refreshMemorySummary`).
    @ObservationIgnored var summaryRefreshing = false

    /// "That's all" or Done. Keeps a summary; discards the transcript.
    func endConversation() async {
        // A reply still on its way is stopped first: left running, it would finish by
        // putting the whole transcript back behind the empty chat
        quiet()
        let transcript = messages
        let began = conversationBegan
        let notes = conversationNotes
        clearChat()
        let checkpoint = summaryID
        summaryID = nil
        guard transcript.contains(where: { message in message["role"]?.string == "assistant" }) else { return }
        await wrapUp(transcript, replacing: checkpoint, startedAt: began, notes: notes)
    }

    // MARK: home screen

    func refreshHeadline() {
        let hour = Calendar.current.component(.hour, from: Date())
        let name = store.snapshot?.displayName.map { displayName in ", \(displayName)" } ?? ""
        // A few ways to say it, chosen afresh each part of the day (steady while it lasts).
        // Every one asks them something, so the conversation has somewhere to start
        let part: String, options: [String]
        switch hour {
        case 5..<12:
            part = "morning"; pill = "MORNING BRIEFING"
            options = ["Good morning\(name). How did you sleep?", "Morning\(name). What's first today?", "Good morning\(name). How are you feeling today?"]
        case 12..<17:
            part = "afternoon"; pill = "YOUR DAY"
            options = ["Good afternoon\(name). How's the day going?", "Afternoon\(name). How's it going so far?", "How's the day treating you\(name)?"]
        case 17..<22:
            part = "evening"; pill = "DAILY REFLECTION"
            options = ["Good evening\(name). How was today?", "Evening\(name). How did the day go?", "Evening\(name). Anything worth telling me about today?"]
        default:
            part = "late"; pill = "LATE NIGHT"
            options = ["It's late\(name). How's your night going?", "Still up\(name)? How are you doing?", "Late one tonight\(name). Want to talk?"]
        }
        if headlineChoice?.part != part { headlineChoice = (part, Int.random(in: 0..<options.count)) }
        headline = options[min(headlineChoice!.index, options.count - 1)]
        if store.snapshot == nil { headline = "Import your Chronicles export to get started."; pill = "WELCOME" }
        let provider = store.settings.aiProvider
        if !APIKeys.ready(store.settings) {
            headline = provider == .anthropic
                ? "Add your Anthropic API key in Settings, or turn on In-App AI in Chronicles."
                : "Add your \(provider.company) API key in Settings → AI."
            pill = "SETUP"
        }
    }

    @ObservationIgnored private var headlineChoice: (part: String, index: Int)?

    func dismissNoted(_ factID: UUID) { noted.removeAll { fact in fact.id == factID } }

    #if DEBUG
    /// Debug builds only (--snapshot … --chat-demo): a sample chat to check the look.
    func debugFill() {
        lines = [ChatLine(who: .you, text: "The doctor said everything looks good!"),
                 ChatLine(who: .smith, text: "*beams* Oh, that's such a relief. You've been carrying that one around all week, and now you can finally put it down."),
                 ChatLine(who: .you, text: "Right? I celebrated with a giant cinnamon roll."),
                 ChatLine(who: .smith, text: "*laughs* As you should. Medical good news legally requires a pastry.",
                          sent: SentInfo(parts: [.init(title: "Your message", text: "Right? I celebrated with a giant cinnamon roll."),
                                                 .init(title: "Earlier in this chat", text: "2 earlier messages in this conversation."),
                                                 .init(title: "Your day, from Chronicles", text: "Now: Thursday 26 November 2026, 10:15.\n\nEvents today: none."),
                                                 .init(title: "Never sent", text: "Journal entry text, money amounts, wellness notes, and anything you keep from AI in Chronicles.")]))]
        turns = [Turn(lineID: lines[2].id, messageCount: 2, text: lines[2].text)]
    }
    #endif

    func dismissConcernsToday() {
        store.updateLocalSettings { settings in for concern in concernsShown { settings.concerns.dismissed[concern.id] = today } }
    }

}

