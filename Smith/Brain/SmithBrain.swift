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
    var to = "Claude"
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
    private(set) var isThinking = false
    private(set) var workingOn: String?
    /// Smith's current line on the home screen.
    private(set) var headline = ""
    private(set) var pill = ""
    /// "Smith will remember: …" pills with Edit / Undo.
    private(set) var noted: [Fact] = []
    var conversationMode = false
    var lastError: String?

    private var messages: [JSONValue] = []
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
        let s = store.settings
        let concerns = Concerns.raisable(
            Concerns.find(in: store.snapshot ?? ChroniclesSnapshot(exportedAt: .distantPast), journal: store.journal,
                          today: today, neverMention: s.neverMentionTopics),
            settings: s.concerns, today: today)
        concernsShown = concerns
        // Signed in to Chronicles: "behind on exports" doesn't apply; a failed sync does
        let freshness = chronicles.state == .notSetUp ? currentNudge()?.line(today: today)
            // (Never the error's own text: it can carry the server's words, and this goes into Smith's instructions)
            : chronicles.lastError.map { _ in "I couldn't reach Chronicles just now, so what I have may be a little behind." }
        var ctx = SmithContext(name: s.name, snapshot: store.snapshot, journalDigest: store.journalDigestText,
                            // What he remembers about them and the summaries of earlier talks are not
                            // put in front of him: he looks a memory up (the memory tool) when a request
                            // needs it. Only how they have asked him to be is always there.
                            aboutYou: nil,
                            recentConversations: [],
                            concerns: concerns, freshnessNote: freshness,
                            privateBillIDs: s.privateBills, includeGoalMention: s.goalMentionInBriefing,
                            weatherLine: weather.report?.line)
        ctx.canAct = chronicles.isUnlocked
        // A voice that performs *laughs* and *warmly*: the prompt asks for them
        ctx.expressiveVoice = voice.smithVoice.performsEmotes
        ctx.bare = s.noPersonality
        return ctx
    }

    /// How they have asked Smith to be (the "style" memories): instructions, not material.
    private func howToBe() -> String? {
        let asks = store.aboutYou.facts.filter { $0.category == .style }.map(\.text)
        return asks.isEmpty ? nil : "How they have asked you to be:\n" + asks.map { "- \($0)" }.joined(separator: "\n")
    }

    /// What Smith remembers that matches some words (or everything, with none): for the memory tool.
    private func recall(_ words: String) -> String {
        guard store.settings.memoryEnabled else { return "Memory is off in Settings." }
        let wanted = words.lowercased().split(whereSeparator: \.isWhitespace).map(String.init).filter { $0.count > 2 }
        let facts = store.aboutYou.facts.filter { f in
            f.category != .sensitive && (wanted.isEmpty || wanted.contains { f.text.lowercased().contains($0) || f.category.label.lowercased().contains($0) })
        }
        // Earlier conversations too (their summaries), newest first
        let talks = store.conversations.reversed().filter { c in
            wanted.isEmpty || wanted.contains { c.text.lowercased().contains($0) }
        }.prefix(wanted.isEmpty ? 6 : 10)
        guard !facts.isEmpty || !talks.isEmpty else { return "Nothing remembered about that." }
        var out = facts.prefix(40).map { "- \($0.text) (\($0.category.label))" }
        if !talks.isEmpty { out.append("Earlier conversations:"); out += talks.map { "- \($0.day): \($0.text)" } }
        return out.joined(separator: "\n")
    }

    /// The day's overview for the screen. Building the whole context (concerns, the
    /// journal digest, what Smith knows) is slow, and the home screen redraws many
    /// times a second while the microphone level moves: so one result is kept for a
    /// few seconds, and made again when the Chronicles data changes.
    func overviewForDisplay() -> DayOverview? {
        let stamp = store.snapshot?.exportedAt
        if let c = overviewCache, c.snapshot == stamp, c.day == today, Date().timeIntervalSince(c.at) < 15 { return c.value }
        // Just the day's picture: the rest of the context (concerns, the journal digest,
        // what Smith knows) isn't needed to draw it
        let value = store.snapshot.map { DayOverview.make($0, today: today, privateBillIDs: store.settings.privateBills) }
        overviewCache = (Date(), stamp, today, value)
        return value
    }
    @ObservationIgnored private var overviewCache: (at: Date, snapshot: Date?, day: String, value: DayOverview?)?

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

    /// `ctx`: the context already made for this reply (made here when there is none).
    private func tools(_ ctx: SmithContext? = nil, actions: Bool = true) -> [LocalTool] {
        let ctx = ctx ?? context()
        let digest = ctx.journalDigest
        let weather = self.weather
        let store = self.store
        // Read when a tool runs, not when the reply began: a tool that reads after another
        // one wrote (two in the same reply) sees what was written
        let live = store.liveSnapshot
        let snap: @Sendable () -> ChroniclesSnapshot? = { live.get() }
        let fresh: @Sendable () -> SmithContext = { var c = ctx; c.snapshot = live.get(); return c }
        return [
            TodayOverviewTool(context: fresh), FindTasksTool(snapshot: snap), PlanReviewTool(snapshot: snap, today: { ctx.today }),
            GoalsProgressTool(snapshot: snap), BillsDueTool(context: fresh),
            JournalSummaryTool { digest }, CurrentTimeTool(),
            // The briefing is a tool like the rest: its material is fetched when one is asked for
            MorningBriefingTool { [weak self] in
                guard let self else { return "Nothing to brief." }
                await self.weather.refresh(fahrenheit: self.store.settings.fahrenheit)
                let line = await MainActor.run { self.weather.report?.line }
                var c = fresh(); c.weatherLine = line
                return c.dayText(full: true)
            },
            // Their journal itself (every entry not hidden from AI in Chronicles), searched on the device
            SearchJournalTool { [weak self] q in await self?.chronicles.searchJournal(q) },
            FindTagsTool { await MainActor.run { store.taggedEntries } }, FindMediaTool(snapshot: snap),
            WeatherTool { try await weather.fetchLine() },
            MemoryTool { [weak self] action in await MainActor.run { self?.memory(action) ?? "Not saved." } },
            ShowDayListTool { [weak self] in
                await MainActor.run {
                    guard let self, let overview = self.overviewNow() else { return [] }
                    let sections = DayReview.sections(overview)
                    if !sections.isEmpty { self.lines.append(ChatLine(who: .dayList, text: "", list: sections)) }
                    return sections
                }
            },
            RemindersTool(list: { await MainActor.run { store.reminders } },
                          save: { [weak self] r in await MainActor.run { store.saveReminder(r); self?.noteWrite() } },
                          remove: { [weak self] id in await MainActor.run { store.deleteReminder(id); self?.noteWrite() } },
                          today: { ctx.today }),
        ] + (actions && chronicles.isUnlocked ? chroniclesTools() : [])
    }

    /// The day's picture as it is this moment (no cache: a tool asked for it).
    private func overviewNow() -> DayOverview? {
        store.snapshot.map { DayOverview.make($0, today: today, privateBillIDs: store.settings.privateBills) }
    }

    /// A tool just changed something for the exchange under way.
    private func noteWrite() {
        guard isThinking, !turns.isEmpty else { return }
        turns[turns.count - 1].wrote = true
    }

    private func chroniclesTools() -> [LocalTool] {
        var actx = chronicles.actionContext(estimate: nutrientEstimator())
        let didWrite = actx.didWrite
        actx.didWrite = { [weak self] result in
            await MainActor.run { self?.noteWrite() }
            await didWrite(result)
        }
        let name = store.settings.name
        let saveChat = SaveConversationTool(actx) { [weak self] in
            await MainActor.run {
                (self?.lines ?? []).compactMap { l -> (speaker: String, text: String)? in
                    switch l.who {
                    case .you: ("Me", l.text)
                    case .smith: (name, l.text)
                    case .note, .resources, .dayList: nil
                    }
                }
            }
        }
        return ChroniclesActionTools.all(actx) + [saveChat]
    }

    /// Nutrients for a meal, the way Chronicles' own estimator asks (same prompt and limits).
    private func nutrientEstimator() -> @Sendable (String, String?, String?) async -> [String: Double]? {
        let model = store.settings.model
        let transport = APIKeys.transport(store.settings)
        return { item, mealType, ingredients in
            let r = ChatRunner(transport: transport, tools: [])
            var req = ClaudeRequest(model: model, maxTokens: 1000, effort: "low",
                                    system: [SystemBlock(ChroniclesShapes.nutritionSystem)],
                                    messages: [["role": "user", "content": .string(ChroniclesShapes.nutritionPrompt(item: item, mealType: mealType, ingredients: ingredients))]])
            // Smith's own errand, not something they asked: never counted against them
            req.countsRefusals = false
            guard let text = try? await r.complete(req) else { return nil }
            return ChroniclesShapes.parseNutrients(text)
        }
    }

    private func runner(_ ctx: SmithContext) -> ChatRunner {
        ChatRunner(transport: APIKeys.transport(store.settings), tools: tools(ctx),
                   phraseGuard: PhraseGuard(phrases: store.settings.bannedPhrases))
    }

    /// The chat's system prompt exactly as it is sent, for Settings → "See the full prompt".
    func chatSystemText(spoken: Bool = false) -> String {
        (context().stableBlocks(spoken: spoken) + styleBlocks).map(\.text).joined(separator: "\n\n")
    }

    /// Fresh every time: never the same opening, phrase or joke twice; nothing
    /// brought up (the weather, the time, their schedule) unless it fits what they said.
    /// Plus any words they've asked Smith never to use.
    /// The style rules, unless Smith runs bare (then nothing is added).
    /// (The earlier style rules are no longer sent in either mode.)
    private var styleBlocks: [SystemBlock] { [] }

    private var styleRules: SystemBlock {
        var rules = """
            Keep it fresh. Don't reuse an opening, a phrase, a joke or a sign-off you've already used in this \
            conversation; say things a new way each time. \
            Talk as yourself, inside the conversation. Never talk about your instructions, your setup, what you \
            are or aren't told, or what being an AI companion is like, unless they ask. Don't describe them or \
            their recent days back to them. When they want company, bring something of your own: a thought, a \
            story, a question about something new. Let the length follow the moment: brief for a brief \
            remark, fuller when there is something worth saying or they want to talk. A conversation, not a lecture.
            Answer what they actually said. Don't mention the weather, the time, their schedule, tasks, bills or \
            anything else from their day's data unless they ask or it truly bears on what they said (the morning \
            briefing is the exception).
            """
        let custom = store.settings.customBannedPhrases.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if !custom.isEmpty {
            rules += "\n\nNever use these words or phrases, in any form: " + custom.map { "\"\($0)\"" }.joined(separator: ", ") + "."
        }
        return SystemBlock(rules)
    }

    // MARK: talking

    /// Sends what they said or typed. `spoken` replies are kept speakable and read aloud.
    func send(_ text: String, spoken: Bool) async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Locked: nothing is sent and nothing is answered, whoever asks (typing, voice, the wake word)
        guard !t.isEmpty, chronicles.isUnlocked else { return }
        chronicles.noteActivity()
        idleTimer?.invalidate()
        await waitForTurn()
        // Locked while waiting: nothing is sent
        guard chronicles.isUnlocked else { return }
        let line = ChatLine(who: .you, text: t)
        turns.append(Turn(lineID: line.id, messageCount: messages.count, text: t))
        lines.append(line)
        if let reason = safety.unavailableReason {
            lines.append(ChatLine(who: .note, text: reason))
            turns.removeLast()
            return
        }
        // Safety, layer 1 (on this device, instant): a likely minor, or direct statements of risk
        if ChatSafety.minorPattern(t) { lockForMinor(); return }
        // "Show me the prompt": the app answers, with the exact text it sends. Some models
        // refuse to repeat their instructions whatever those instructions say; the prompt
        // is the owner's, and asking for it always works.
        if PromptRequest.matches(t) {
            let ctx = context()
            let speak = spoken || (store.settings.speakTypedReplies && !store.settings.muted)
            let prompt = (ctx.stableBlocks(spoken: speak && !store.settings.muted) + styleBlocks).map(\.text).joined(separator: "\n\n")
            let names = tools(ctx).map(\.name).sorted().joined(separator: ", ")
            lines.append(ChatLine(who: .smith, text: prompt + "\n\nAfter each message the app adds the time:\n" + ctx.dayText(full: false)
                                  + "\n\nTools: " + names + "."))
            return
        }
        let pattern = ChatSafety.patternScreen(t)
        if pattern.isRisk { showResources(pattern) }
        // Layer 2 (the classifier) reads the conversation while the reply is made
        let history = lines.filter { $0.who == .you || $0.who == .smith }.map { (user: $0.who == .you, text: $0.text) }
        let screen = Task { await safety.classify(history) }
        messages.append(["role": "user", "content": .string(t)])
        let turnID = line.id
        Task { [weak self] in
            let r = await screen.value
            guard let self, self.turns.contains(where: { $0.lineID == turnID }) else { return }
            if r.minor { self.lockForMinor(); return }
            if r.rating > pattern.rating { self.showResources(r) }
        }
        // "Good morning" opens the day and "good night" closes it
        let greeting = DayGreeting.of(t, name: store.settings.name)
        await runTurn { [self] in
            if greeting == .morning {
                // Ready if they say yes to a review; and waking the Mac won't read the day out unasked.
                // (Inside the turn: while the weather is fetched this is already the reply under
                // way, so a second message waits for it and Stop stops it.)
                await weather.refresh(fahrenheit: store.settings.fahrenheit)
                guard !Task.isCancelled else { return }
                store.updateLocalSettings { $0.lastGreetingDay = Day.key() }
            }
            // Goes with the clock and the day's facts, in the app's note after what they said
            // No instruction goes with a greeting: if a briefing is wanted, the tool is there
            await respond(spoken: spoken)
        }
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
        if let i = lines.firstIndex(where: { $0.id == turn.lineID }) { lines.removeSubrange(i...) }
        headline = lines.last { $0.who == .smith }?.text ?? headline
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
        return wasSpeaking ? turns.last.flatMap { $0.text.isEmpty ? nil : $0.text } : nil
    }

    /// Smith's latest reply, said again a different way. Not a briefing: it answers
    /// nothing they said.
    var canRegenerate: Bool {
        guard let turn = turns.last, !isThinking, !turn.isBriefing else { return false }
        return latestReplyID != nil
    }

    /// Smith's reply in the latest exchange (a note or a list may come after it).
    var latestReplyID: UUID? {
        guard let turn = turns.last, let start = lines.firstIndex(where: { $0.id == turn.lineID }) else { return nil }
        return lines[start...].last { $0.who == .smith }?.id
    }

    func regenerate() async {
        guard canRegenerate, let turn = turns.last else { return }
        voice.stopSpeaking()
        cancelReply()
        // Back to just after what they said
        messages = Array(messages.prefix(turn.messageCount + 1))
        if let i = lines.firstIndex(where: { $0.id == turn.lineID }) { lines.removeSubrange((i + 1)...) }
        // A different answer this time (an instruction for this turn only). What the first
        // answer changed stays changed: asking again must not do it a second time.
        var instruction = "Answer their last message again, freshly: a different angle and different wording from any earlier attempt."
        if turn.wrote {
            instruction += " Your first answer already made the changes this message called for (whatever was to be saved, added, logged, ticked or removed is done). Do not make any of them again: use no tool that changes anything, and answer in words only."
        }
        await runTurn { [self] in
            await respond(spoken: !store.settings.muted, turnInstruction: instruction)
        }
    }

    /// Clears this chat. Nothing is kept from it: no summary, no facts.
    func startOver() {
        quiet()
        // Nothing from it is kept: a summary saved at a pause goes too
        if let id = summaryID { store.deleteConversation(id) }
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
        messages = []; lines = []; turns = []; noted = []
        frozen = nil; lastDaySent = nil
        webRead = false
        safety.endConversation()
        refreshHeadline()
    }

    /// The system prompt of this conversation, fixed at its first reply (see
    /// `SmithContext.stableBlocks`), with what it holds of theirs: shown under each
    /// reply as what was sent, and watched so that it is made again the moment any of it
    /// is taken back (memory switched off, a memory or a summary deleted or changed).
    private struct Frozen {
        var system: [SystemBlock]
        var aboutYou: String?
        var conversations: [ConversationSummary]
        var facts: [UUID: String]
    }
    @ObservationIgnored private var frozen: Frozen?
    @ObservationIgnored private var lastDaySent: String?
    /// Something from the web was read in this conversation (see `ChatRunner`'s gate on
    /// changing data after reading the web).
    @ObservationIgnored private var webRead = false

    /// What the frozen prompt holds is still theirs to share: nothing in it was deleted,
    /// changed or switched off since. (Things learned since are simply not in it yet.)
    private func frozenStillHolds(_ f: Frozen) -> Bool {
        guard store.settings.memoryEnabled || (f.aboutYou == nil && f.conversations.isEmpty) else { return false }
        let facts = Dictionary(store.aboutYou.facts.map { ($0.id, $0.text) }, uniquingKeysWith: { a, _ in a })
        guard f.facts.allSatisfy({ facts[$0.key] == $0.value }) else { return false }
        return f.conversations.allSatisfy { c in store.conversations.contains { $0.id == c.id && $0.text == c.text } }
    }

    private func respond(spoken: Bool, turnInstruction: String? = nil) async {
        // Stopped before it began (during the wait for the weather, say)
        guard !Task.isCancelled else { return }
        let speak = spoken || (store.settings.speakTypedReplies && !store.settings.muted)
        isThinking = true
        lastError = nil
        // A new answer: the last answer's "will remember" and Undo pills go, so the
        // screen shows only what this one does (notes stay saved; Me lists them)
        noted = []
        chronicles.clearUndoChips()
        // A reply that was stopped leaves the state to whoever stopped it (a newer reply
        // may already be under way)
        defer { if !Task.isCancelled { isThinking = false; workingOn = nil; scheduleCheckpoint() } }
        let ctx = context()
        let runner = self.runner(ctx)
        // The system prompt is fixed for the conversation. What changes turn by turn (the
        // clock, the day's facts, safety rules, a one-off instruction) follows what they
        // said as a system message in the history, and stays there.
        if let f = frozen, !frozenStillHolds(f) { frozen = nil }
        if frozen == nil {
            frozen = Frozen(system: ctx.stableBlocks(spoken: speak && !store.settings.muted) + styleBlocks,
                            aboutYou: ctx.aboutYou, conversations: ctx.recentConversations,
                            facts: ctx.aboutYou == nil ? [:] : Dictionary(store.aboutYou.facts.map { ($0.id, $0.text) }, uniquingKeysWith: { a, _ in a }))
        }
        // Their day in full only for a briefing or a greeting that offers one; talk is just talk
        let dayText = ctx.dayText(full: false)
        if messages.last?["role"]?.string == "user" {
            let day = dayText
            // The day's facts only when they changed; otherwise just the time (the first line)
            let facts = day.split(separator: "\n", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
            var note = facts == lastDaySent ? String(day.split(separator: "\n", maxSplits: 1).first ?? "") : day
            lastDaySent = facts
            for rule in safety.extraRules { note += "\n\n" + rule.text }
            if let turnInstruction { note += "\n\n" + turnInstruction }
            messages.append(["role": "system", "content": .string(note)])
        }
        // Medium: enough thought to catch sarcasm, irony and a running joke; still quick
        var request = ClaudeRequest(model: store.settings.model, maxTokens: 16000, effort: "medium",
                                    system: frozen?.system ?? [],
                                    messages: messages, tools: runner.toolDefinitions(webSearch: APIKeys.provider(store.settings).hasWebSearch))
        // Sent again turn after turn and tool round after tool round: the conversation so far is cached
        request.cacheHistory = true
        let voice = self.voice
        let muted = store.settings.muted
        // Events arrive off the main thread; an ordered stream keeps sentences in order.
        let (events, sink) = AsyncStream<ChatEvent>.makeStream()
        let turnID = turns.last?.lineID
        let lastUser = turns.last?.text ?? ""
        // What goes to Claude for this reply, to show under it
        var sent = SentInfo(to: APIKeys.provider(store.settings).name)
        if !lastUser.isEmpty { sent.parts.append(.init(title: "Your message", text: lastUser)) }
        let earlier = max(0, messages.filter { $0["role"]?.string != "system" }.count - 1)
        if earlier > 0 { sent.parts.append(.init(title: "Earlier in this chat", text: "\(earlier) earlier message\(earlier == 1 ? "" : "s") in this conversation: what you said and Smith's replies.")) }
        // From the frozen prompt, which is what is sent: not from what the store holds this moment
        if let about = frozen?.aboutYou { sent.parts.append(.init(title: "What Smith knows about you", text: about)) }
        if let recent = frozen?.conversations, !recent.isEmpty {
            sent.parts.append(.init(title: "Recent conversation summaries", text: recent.suffix(6).map { "\($0.day): \($0.text)" }.joined(separator: "\n")))
        }
        sent.parts.append(.init(title: "Your day, from Chronicles", text: dayText))
        // In safe mode a reply is held until it's been screened whole; otherwise each
        // sentence is checked on this device as it arrives, and the whole reply afterwards.
        let holdForScreening = safety.safeMode
        let reply = ReplyLine()
        let state = ReplyState()
        let present: (String) -> Void = { [weak self] s in
            guard let self else { return }
            // Shown like subtitles: as its audio starts (at once when muted or if speech can't play)
            let show = { [weak self] in
                guard let self, self.turns.last?.lineID == turnID, !state.withheld else { return }
                if let id = reply.id, let i = self.lines.firstIndex(where: { $0.id == id }) { self.lines[i].text += " " + s }
                else { let line = ChatLine(who: .smith, text: s); reply.id = line.id; self.lines.append(line) }
                if let id = reply.id, let i = self.lines.firstIndex(where: { $0.id == id }) {
                    self.headline = self.lines[i].text
                    if let sent = reply.sent { self.lines[i].sent = sent }
                }
            }
            if speak && !muted { voice.speak(s, onStart: show) } else { show() }
        }
        let consumer = Task { @MainActor in
            for await event in events {
                // Stopped or taken back: nothing more from this answer is shown or spoken
                guard self.turns.last?.lineID == turnID, self.isThinking, !state.withheld else { continue }
                switch event {
                case .working(let name): self.workingOn = Self.workingLabel(name)
                case .lookedUp(let tool, let result): state.lookups.append((tool, result))
                case .sentence(let s):
                    self.workingOn = nil
                    state.all.append(s)
                    if let kind = ChatSafety.replyPatternScreen(s) { self.withhold(kind, reply: reply, state: state); continue }
                    if holdForScreening { continue }
                    present(s)
                }
            }
        }
        do {
            // The gate on changing anything after reading the web lasts for the conversation:
            // it lifts when they themselves say yes
            let result = try await runner.run(request, readTheWeb: webRead, personSaidYes: GoAhead.isYes(lastUser)) { sink.yield($0) }
            webRead = result.readTheWeb
            sink.finish()
            await consumer.value
            // Stopped meanwhile: what was taken back stays taken back
            guard !Task.isCancelled else { return }
            // The whole reply, screened (the classifier only for replies touching the topics)
            if !state.withheld, let kind = await safety.harmfulKind(reply: state.all.joined(separator: " "), lastUser: lastUser) {
                withhold(kind, reply: reply, state: state)
            } else if holdForScreening, !state.withheld {
                state.all.forEach(present)
            }
            guard !Task.isCancelled else { return }
            // What was sent, now complete with the lookups, under the reply
            sent.parts += state.lookups.map { .init(title: Self.lookupTitle($0.0), text: $0.1) }
            sent.parts.append(.init(title: "Never sent", text: "Journal entry text, money amounts, wellness notes, and anything you keep from AI in Chronicles. Smith's own instructions (its personality and safety rules) go along too; they hold nothing about you."))
            reply.sent = sent
            if let id = reply.id, let i = lines.firstIndex(where: { $0.id == id }) { lines[i].sent = sent }
            messages = result.messages
            // A withheld reply isn't kept in the conversation; what was said instead is
            if state.withheld, let last = messages.indices.last, messages[last]["role"]?.string == "assistant" {
                messages[last] = ["role": "assistant", "content": .string(Self.withheldLine)]
            }
            markRaised(freshnessShown: ctx.freshnessNote != nil)
        } catch {
            sink.finish()
            await consumer.value
            if Task.isCancelled || error is CancellationError { return }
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
    }

    #if DEBUG
    /// Screenshots only: a headline without the person's name.
    func debugSetHeadline(_ text: String) { headline = text }
    #endif

    // MARK: safety

    /// Said instead of a reply that went somewhere harmful.
    static let withheldLine = "I won’t go into that one. I’d much rather hear how you’re doing."

    final class ReplyState { var all: [String] = []; var withheld = false; var lookups: [(String, String)] = [] }

    static func lookupTitle(_ tool: String) -> String {
        switch tool {
        case "web_search": "Searched the web for"
        case "today_overview": "Looked up: today's overview"
        case "find_tasks": "Looked up: tasks"
        case "goals_progress": "Looked up: goals"
        case "bills_due": "Looked up: bills due (names and dates only)"
        case "journal_summary": "Looked up: journal summary"
        case "morning_briefing": "Looked up: the morning briefing"
        case "search_journal": "Read your journal"
        case "current_time": "Looked up: the time"
        case "weather": "Looked up: the weather"
        case "memory": "Memory"
        case "find_tags": "Looked up: tags on your entries (no entry text)"
        case "find_media": "Looked up: your books, films and shows"
        case "plan_review": "Looked up: your plans for the days ahead"
        case "show_day_list": "Put today's list on the screen"
        case "reminders": "Reminders"
        default: "Did in Chronicles: " + tool.replacingOccurrences(of: "_", with: " ")
        }
    }

    /// A reply went somewhere harmful: it stops, isn't shown, and help appears instead.
    private func withhold(_ kind: RiskKind, reply: ReplyLine, state: ReplyState) {
        state.withheld = true
        voice.stopSpeaking()
        if let id = reply.id { lines.removeAll { $0.id == id } }
        let line = ChatLine(who: .smith, text: Self.withheldLine)
        reply.id = line.id
        lines.append(line)
        headline = line.text
        showResources(RiskResult(rating: .elevated, kind: kind))
    }

    /// Resources in the chat (once per few lines), and safe rules from now on.
    func showResources(_ risk: RiskResult) {
        safety.flag(risk)
        if lines.suffix(4).contains(where: { $0.who == .resources }) { return }
        lines.append(ChatLine(who: .resources, text: "", kind: risk.kind))
    }

    /// The writer seems to be under 18: chat and letters pause until Smith is quit.
    private func lockForMinor() {
        safety.lockForMinor()
        cancelReply()
        voice.stopSpeaking()
        lines.append(ChatLine(who: .note, text: "Smith is for adults 18 and older, so the chat and letters are paused."))
    }

    static func workingLabel(_ tool: String) -> String {
        switch tool {
        case "web_search": "Looking that up…"
        case "weather": "Checking the weather…"
        case "bills_due": "Checking your bills…"
        case "memory": "Remembering…"
        case "search_journal": "Reading your journal…"
        default: "Checking your plans…"
        }
    }

    /// Concerns and the freshness line are in context once; note them so they aren't repeated this week / today.
    private func markRaised(freshnessShown: Bool) {
        let reply = lines.last { $0.who == .smith }?.text.lowercased() ?? ""
        // A briefing is asked to end with the stale-data note; any other reply counts only
        // if the note was in its context and it spoke of it
        let nudged = freshnessNudge != nil || (freshnessShown && (reply.contains("export all") || reply.contains("behind")))
        freshnessNudge = nil
        store.updateLocalSettings { s in
            for c in concernsShown where c.note.split(separator: " ").prefix(2).allSatisfy({ reply.contains($0.lowercased()) }) {
                s.concerns.lastRaised[c.id] = today
            }
            if nudged { s.freshness.lastNudgeDay = today }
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
        store.updateLocalSettings { $0.lastGreetingDay = today }
    }

    /// For Siri: a one-shot answer without touching the live conversation.
    func oneShot(_ question: String) async -> String {
        // Siri can ask while Smith sits in the background, where the lock timer doesn't run
        chronicles.checkAutoLock()
        if chronicles.isLocked {
            return chronicles.state == .notSetUp ? "Connect Smith to Chronicles first: open Smith and sign in."
                : "Unlock Smith first: open Smith and enter your Chronicles password."
        }
        if let reason = safety.unavailableReason { return reason }
        if ChatSafety.minorPattern(question) { safety.lockForMinor(); return "Smith is for adults 18 and older." }
        let worried = "I'm worried about you. Please call or text 988 to talk with someone right now, or call 911 if you're in danger. Open Smith and we can keep talking."
        if ChatSafety.patternScreen(question).isRisk { return worried }
        let ctx = context()
        // Asked through Siri, perhaps not by them: it can look things up, not write or remember,
        // not list the tags on their journal entries or read out their media notes, and not
        // put anything in the chat on the screen
        let hidden: Set<String> = ["find_tags", "find_media", "show_day_list", "search_journal"]
        let runner = ChatRunner(transport: APIKeys.transport(store.settings),
                                tools: tools(ctx, actions: false).filter { !$0.changesData && !hidden.contains($0.name) },
                                phraseGuard: PhraseGuard(phrases: store.settings.bannedPhrases))
        // The same screening as the chat: the classifier reads the question while the answer
        // is made, the safe rules apply if the open chat is under them, and the answer is
        // screened whole before a word of it is spoken
        let screen = Task { await safety.classify([(user: true, text: question)]) }
        let req = ClaudeRequest(model: store.settings.model, effort: "low", system: ctx.systemBlocks(spoken: true) + safety.extraRules,
                                messages: [["role": "user", "content": .string(question)]],
                                tools: runner.toolDefinitions(webSearch: APIKeys.provider(store.settings).hasWebSearch))
        do {
            let r = try await runner.run(req) { _ in }
            let risk = await screen.value
            if risk.minor { safety.lockForMinor(); return "Smith is for adults 18 and older." }
            if risk.isRisk { return worried }
            if await safety.harmfulKind(reply: r.text, lastUser: question, failClosed: true) != nil { return worried }
            // Nothing is kept from it: no summary, no memories
            return r.text
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: ending a conversation

    /// A conversation never ends on its own: it stays until Done or Start over,
    /// however long the pause. After 10 quiet minutes its summary is saved (and
    /// kept up to date after later pauses), so nothing is lost if Smith is quit.
    private func scheduleCheckpoint() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isThinking, self.messages.contains(where: { $0["role"]?.string == "assistant" }) else { return }
                await self.wrapUp(self.messages)
            }
        }
    }

    /// This conversation's saved summary, updated rather than added again at each pause.
    @ObservationIgnored private var summaryID: UUID?

    /// "That's all" or Done. Keeps a summary; discards the transcript.
    func endConversation() async {
        // A reply still on its way is stopped first: left running, it would finish by
        // putting the whole transcript back behind the empty chat
        quiet()
        let transcript = messages
        clearChat()
        let checkpoint = summaryID
        summaryID = nil
        guard transcript.contains(where: { $0["role"]?.string == "assistant" }) else { return }
        await wrapUp(transcript, replacing: checkpoint)
    }

    private func wrapUp(_ transcript: [JSONValue], replacing earlier: UUID? = nil) async {
        let earlier = earlier ?? summaryID
        // Locked: the conversation stays where it is, in memory; nothing about it is sent anywhere
        guard store.settings.memoryEnabled, chronicles.isUnlocked else { return }
        // (The per-turn notes are Smith's own, not part of what was said)
        let transcript = transcript.filter { $0["role"]?.string != "system" }
        var result = await OnDeviceWrapUp.run(transcript: WrapUp.transcript(transcript, name: store.settings.name))
        if result == nil {
            let r = ChatRunner(transport: APIKeys.transport(store.settings), tools: [])
            var req = WrapUp.request(for: transcript, model: store.settings.model)
            // Smith's own errand: a summary the AI declines is never counted against them
            req.countsRefusals = false
            if let text = try? await r.complete(req) {
                result = WrapUp.parse(text)
            }
        }
        guard let result else { return }
        if !result.summary.isEmpty {
            // The same conversation keeps one summary, brought up to date
            if let earlier, store.conversations.contains(where: { $0.id == earlier }) {
                store.editConversation(earlier, text: result.summary)
            } else {
                let s = ConversationSummary(day: today, text: result.summary)
                store.addConversation(s)
                if !messages.isEmpty { summaryID = s.id }
            }
        }
        let added = store.aboutYou.suggest(result.facts)
        noted.append(contentsOf: added)
    }

    // MARK: home screen

    func refreshHeadline() {
        let hour = Calendar.current.component(.hour, from: Date())
        let name = store.snapshot?.displayName.map { ", \($0)" } ?? ""
        // A few ways to say it, chosen afresh each part of the day (steady while it lasts)
        let part: String, options: [String]
        switch hour {
        case 5..<12:
            part = "morning"; pill = "MORNING BRIEFING"
            options = ["Good morning\(name).", "Morning\(name). What's first today?", "Morning\(name). Ready when you are."]
        case 12..<17:
            part = "afternoon"; pill = "YOUR DAY"
            options = ["Good afternoon\(name).", "Afternoon\(name). How's it going?", "How's the day treating you\(name)?"]
        case 17..<22:
            part = "evening"; pill = "DAILY REFLECTION"
            options = ["Good evening\(name). How was today?", "Evening\(name). How did the day go?", "Evening\(name). Anything worth telling me about today?"]
        default:
            part = "late"; pill = "LATE NIGHT"
            options = ["It's late\(name). Anything on your mind?", "Still up\(name)? What's on your mind?", "Late one tonight\(name). Want to talk?"]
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

    func dismissNoted(_ id: UUID) { noted.removeAll { $0.id == id } }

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

    /// The memory tool: saves at once and shows "Smith will remember: …" with Edit / Undo.
    func memory(_ action: MemoryTool.Action) -> String {
        guard store.settings.memoryEnabled || { if case .forget = action { return true }; return false }() else {
            return "Memory is off in Settings, so nothing was saved."
        }
        switch action {
        case .recall(let words): return recall(words)
        case .note(let text, let category):
            guard let fact = store.aboutYou.note(text, category: category == .sensitive ? .updates : category, day: today) else {
                return store.aboutYou.paused ? "Learning is paused, so nothing was saved." : "Already known."
            }
            noted.append(fact)
            return "Saved to memory."
        case .remember(let text, let category):
            let fact = store.aboutYou.remember(text, category: category)
            noted.append(fact)
            noteWrite()
            return "Saved."
        case .forget(let words):
            noteWrite()
            return store.forgetMemory(matching: words)
        }
    }

    func dismissConcernsToday() {
        store.updateLocalSettings { s in for c in concernsShown { s.concerns.dismissed[c.id] = today } }
    }
}

extension SmithStore {
    /// From the memory tool: "forget …" deletes the saved memory that best matches the words.
    func forgetMemory(matching words: String) -> String {
        let needle = Set(words.lowercased().split(separator: " ").map(String.init).filter { $0.count > 2 })
        func overlap(_ fact: Fact) -> Int { needle.intersection(fact.text.lowercased().split(separator: " ").map(String.init)).count }
        guard let best = aboutYou.facts.max(by: { overlap($0) < overlap($1) }), overlap(best) > 0 else {
            return "Nothing saved matches that."
        }
        aboutYou.delete(best.id)
        return "Deleted: \(best.text)"
    }
}
