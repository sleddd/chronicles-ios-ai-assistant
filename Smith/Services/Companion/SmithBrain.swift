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
        let value = store.snapshot.map { DayOverview.make($0, today: today, privateBillIDs: store.settings.privateBills) }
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

    /// The tools the chat is given. For now (4 December 2026) only ones that hand over
    /// information: the time, the weather, what was saved, their journal and their media,
    /// their day, tasks, week, goals, bills and medications; and the tools that change their
    /// schedule (`scheduleTools`). No briefing, and no other Chronicles actions: those are
    /// kept in `assistantTools`.
    /// `smithContext`: the context already made for this reply (made here when there is none).
    /// All of Smith's tools, and web search. `false` gives him none at all.
    static let toolsOn = true

    private func tools(_ smithContext: SmithContext? = nil, actions: Bool = true) -> [LocalTool] {
        guard Self.toolsOn else { return [] }
        let smithContext = smithContext ?? context()
        let weather = self.weather
        let store = self.store
        let live = store.liveSnapshot
        let currentSnapshot: @Sendable () -> ChroniclesSnapshot? = { live.get() }
        let fresh: @Sendable () -> SmithContext = { var refreshed = smithContext; refreshed.snapshot = live.get(); return refreshed }
        // Each read of Chronicles syncs first, and says when its data is from
        let synced: @Sendable () async -> String = { [weak self] in await self?.freshenChronicles() ?? "" }
        let reads: [LocalTool] = [
            TodayOverviewTool(context: fresh), FindTasksTool(snapshot: currentSnapshot), PlanReviewTool(snapshot: currentSnapshot, today: { smithContext.today }),
            GoalsProgressTool(snapshot: currentSnapshot), BillsDueTool(context: fresh),
            MedicationsTool(snapshot: currentSnapshot, today: { smithContext.today }), FindMediaTool(snapshot: currentSnapshot),
            PrioritiesTool(snapshot: currentSnapshot),
        ]
        let chat: [LocalTool] = reads.map { FreshRead($0, before: synced) } + [
            CurrentTimeTool(),
            WeatherTool { try await weather.fetchLine() },
            NewsTool(),
            MemoryTool { [weak self] action in await MainActor.run { self?.memory(action) ?? "Not saved." } },
            SearchJournalTool { [weak self] query in await self?.chronicles.searchJournal(query) },
            FindTagsTool { await MainActor.run { store.taggedEntries } },
            ReactTool { [weak self] emoji in await MainActor.run { self?.react(emoji) ?? false } },
            ExpressTool { [weak self] orbExpression in await MainActor.run { self?.express(orbExpression, waitForReply: true) } },
        ] + (actions && chronicles.isUnlocked ? scheduleTools() : [])
        // Every other tool Smith has, too (the briefing, the day list, reminders, the journal
        // summary, doses, habits, bills, tags…): each once, the ones above first
        var seen = Set(chat.map(\.name))
        let more = assistantTools(smithContext, actions: actions).filter { seen.insert($0.name).inserted }
        return chat + more
    }

    /// Acting in Chronicles. Their schedule (tasks, events, blockers, the priorities list, a plan
    /// of several changes at once, and Undo) and their recipes and shopping list change something
    /// only when `explicit` is true (they asked, or said yes). Meal, Media, wellness and journal writes
    /// have Undo. Media writes and the wellness eating rating require a direct request. Saved conversations
    /// and messages are copied word for word by the app.
    /// (Doses, habits, tags, bills and the rest come from `assistantTools`, added in `tools`.)
    private func scheduleTools() -> [LocalTool] {
        let userMessage = turns.last?.text ?? ""
        var actionContext = chronicles.actionContext(estimate: nutrientEstimator())
        let didWrite = actionContext.didWrite
        actionContext.didWrite = { [weak self] result in
            await MainActor.run { self?.noteWrite() }
            await didWrite(result)
        }
        return [AddTaskTool(actionContext), SetTaskStatusTool(actionContext), EditTaskTool(actionContext), TaskBlockersTool(actionContext), DeleteTaskTool(actionContext),
                EditPrioritiesTool(actionContext), EditEventTool(actionContext), ApplyPlanTool(actionContext), UndoChangeTool(actionContext),
                LogMealTool(actionContext, userMessage: userMessage), UpdateWellnessTool(actionContext, userMessage: userMessage),
                AddMediaTool(actionContext, userMessage: userMessage), UpdateMediaTool(actionContext, userMessage: userMessage), SaveNoteTool(actionContext),
                AddRecipeTool(actionContext), UpdateRecipeTool(actionContext), AddToShoppingListTool(actionContext),
                // Word for word, copied by the app (never retyped by the model): this conversation, or
                // something they sent in it, such as a pasted chat
                SaveConversationTool(actionContext) { [weak self] in await self?.transcriptLines() ?? [] },
                SaveMessageTool(actionContext) { [weak self] in await self?.theirMessages() ?? [] }]
    }

    /// This conversation as (who said it, exactly what was said), in order.
    private func transcriptLines() async -> [(speaker: String, text: String)] {
        await MainActor.run {
            let name = store.settings.name
            return lines.compactMap { line -> (speaker: String, text: String)? in
                switch line.who {
                case .you: ("Me", line.text)
                case .smith: (name, line.text)
                case .note, .resources, .dayList: nil
                }
            }
        }
    }

    /// What they sent in this conversation, in order.
    private func theirMessages() async -> [String] {
        await MainActor.run { lines.filter { $0.who == .you }.map(\.text) }
    }

    /// The assistant tools (the day, tasks, plans, goals, bills, the briefing, the day list,
    /// reminders, and acting in Chronicles). Not offered for now: see `tools`.
    private func assistantTools(_ smithContext: SmithContext? = nil, actions: Bool = true) -> [LocalTool] {
        let smithContext = smithContext ?? context()
        let digest = smithContext.journalDigest
        let weather = self.weather
        let store = self.store
        // Read when a tool runs, not when the reply began: a tool that reads after another
        // one wrote (two in the same reply) sees what was written
        let live = store.liveSnapshot
        let currentSnapshot: @Sendable () -> ChroniclesSnapshot? = { live.get() }
        let fresh: @Sendable () -> SmithContext = { var refreshed = smithContext; refreshed.snapshot = live.get(); return refreshed }
        return [
            TodayOverviewTool(context: fresh), FindTasksTool(snapshot: currentSnapshot), PlanReviewTool(snapshot: currentSnapshot, today: { smithContext.today }),
            GoalsProgressTool(snapshot: currentSnapshot), BillsDueTool(context: fresh),
            JournalSummaryTool { digest }, CurrentTimeTool(),
            // The briefing is a tool like the rest: its material is fetched when one is asked for
            MorningBriefingTool { [weak self] in
                guard let self else { return "Nothing to brief." }
                await self.weather.refresh(fahrenheit: self.store.settings.fahrenheit)
                let line = await MainActor.run { self.weather.report?.line }
                var dayContext = fresh(); dayContext.weatherLine = line
                return dayContext.dayText(full: true)
            },
            // Their journal itself (every entry not hidden from AI in Chronicles), searched on the device
            SearchJournalTool { [weak self] query in await self?.chronicles.searchJournal(query) },
            FindTagsTool { await MainActor.run { store.taggedEntries } }, FindMediaTool(snapshot: currentSnapshot),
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
                          save: { [weak self] reminder in await MainActor.run { store.saveReminder(reminder); self?.noteWrite() } },
                          remove: { [weak self] reminderID in await MainActor.run { store.deleteReminder(reminderID); self?.noteWrite() } },
                          today: { smithContext.today }),
        ] + (actions && chronicles.isUnlocked ? chroniclesTools() : [])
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

    /// Before a tool reads Chronicles: a sync (unless one just happened), then when the data is from.
    private func freshenChronicles() async -> String {
        await chronicles.refreshIfStale()
        guard let exportedAt = store.snapshot?.exportedAt else { return "No Chronicles data yet." }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = Calendar.current.isDateInToday(exportedAt) ? "'today at' h:mm a" : "EEEE d MMMM 'at' h:mm a"
        var line = "Chronicles data as of \(formatter.string(from: exportedAt))."
        if chronicles.isUnlocked, chronicles.lastError != nil { line += " The latest sync with Chronicles failed." }
        return line
    }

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
        guard let lineIndex = lines.firstIndex(where: { $0.id == lineID }), lines[lineIndex].who == .smith else { return }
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
    private func react(_ emoji: String?) -> Bool {
        guard let lineID = turns.last?.lineID, let lineIndex = lines.firstIndex(where: { $0.id == lineID }), lines[lineIndex].who == .you else { return false }
        lines[lineIndex].reaction = emoji
        return true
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
        var actionContext = chronicles.actionContext(estimate: nutrientEstimator())
        let didWrite = actionContext.didWrite
        actionContext.didWrite = { [weak self] result in
            await MainActor.run { self?.noteWrite() }
            await didWrite(result)
        }
        let saveChat = SaveConversationTool(actionContext) { [weak self] in await self?.transcriptLines() ?? [] }
        return ChroniclesActionTools.all(actionContext, userMessage: turns.last?.text ?? "") + [saveChat]
    }

    /// Nutrients for a meal, the way Chronicles' own estimator asks (same prompt and limits).
    private func nutrientEstimator() -> @Sendable (String, String?, String?) async -> [String: Double]? {
        let model = store.settings.model
        let transport = APIKeys.transport(store.settings)
        return { item, mealType, ingredients in
            let nutrientRunner = ChatRunner(transport: transport, tools: [])
            var request = ClaudeRequest(model: model, maxTokens: 1000, effort: "low",
                                        system: [SystemBlock(ChroniclesShapes.nutritionSystem)],
                                        messages: [["role": "user", "content": .string(ChroniclesShapes.nutritionPrompt(item: item, mealType: mealType, ingredients: ingredients))]])
            // Smith's own errand, not something they asked: never counted against them
            request.countsRefusals = false
            guard let text = try? await nutrientRunner.complete(request) else { return nil }
            return ChroniclesShapes.parseNutrients(text)
        }
    }

    /// `exposure`: only some tools in front of him (the chat); nil gives every tool (Siri).
    private func runner(_ smithContext: SmithContext, exposure: ToolExposure? = nil) -> ChatRunner {
        let all = tools(smithContext)
        var chatRunner = ChatRunner(transport: APIKeys.transport(store.settings),
                                   tools: all + (exposure.map { toolExposure in [DiscoverToolsTool(exposure: toolExposure, catalog: Dictionary(all.map { ($0.name, $0.description) }, uniquingKeysWith: { first, _ in first }))] } ?? []),
                                   phraseGuard: PhraseGuard(phrases: store.settings.bannedPhrases))
        chatRunner.exposure = exposure
        return chatRunner
    }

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
        let sent = chatRunner.tools.filter { exposure.contains($0.name) }
        var text = PromptReadout.text(system: smithContext.stableBlocks(spoken: spoken).map(\.text).joined(separator: "\n\n"),
                                      afterEachMessage: after, tools: sent, webSearch: false)
        let later = chatRunner.tools.map(\.name).filter { !exposure.contains($0) }.sorted() + (web ? ["web_search"] : [])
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
        let pattern = ChatSafety.patternScreen(message)
        if pattern.isRisk { showResources(pattern) }
        // Layer 2 (the classifier) reads the conversation while the reply is made
        let history = lines.filter { $0.who == .you || $0.who == .smith }.map { line in (user: line.who == .you, text: line.text) }
        let screen = Task { await safety.classify(history) }
        // Reactions they put on his messages (or took off) since their last message go with this one
        let reacted = reactionNotes()
        if !turns.isEmpty { turns[turns.count - 1].reactionsBefore = reacted.before }
        messages.append(["role": "user", "content": .string(reacted.notes.isEmpty ? message : reacted.notes.joined(separator: "\n") + "\n\n" + message)])
        lastReactionNotes = reacted.notes
        let turnID = line.id
        Task { [weak self] in
            let classified = await screen.value
            guard let self, self.turns.contains(where: { $0.lineID == turnID }) else { return }
            if classified.minor { self.lockForMinor(); return }
            if classified.rating > pattern.rating { self.showResources(classified) }
        }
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
        if let lineIndex = lines.firstIndex(where: { $0.id == turn.lineID }) { lines.removeSubrange(lineIndex...) }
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
        guard let turn = turns.last, let start = lines.firstIndex(where: { $0.id == turn.lineID }) else { return nil }
        return lines[start...].last { $0.who == .smith }?.id
    }

    func regenerate() async {
        guard canRegenerate, let turn = turns.last else { return }
        voice.stopSpeaking()
        cancelReply()
        // Back to just after what they said
        messages = Array(messages.prefix(turn.messageCount + 1))
        if let lineIndex = lines.firstIndex(where: { $0.id == turn.lineID }) {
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
    @ObservationIgnored private var conversationNotes: Set<UUID> = []
    @ObservationIgnored private var conversationBegan = Date()
    @ObservationIgnored private var lastDaySent: String?
    /// Something from the web was read in this conversation (see `ChatRunner`'s gate on
    /// changing data after reading the web).
    @ObservationIgnored private var webRead = false
    /// How the conversation was read after the latest reply (`ConversationState`); nil before the
    /// first. Working state for this conversation only: never saved, never in AI Memory.
    @ObservationIgnored private var conversationState: ConversationState?

    private func respond(spoken: Bool, turnInstruction: String? = nil) async {
        // Stopped before it began (during the wait for the weather, say)
        guard !Task.isCancelled else { return }
        let speak = spoken || (store.settings.speakTypedReplies && !store.settings.muted)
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
        let stateNote = stateOn ? stateSent.map(\.note) : nil
        // Four tools with every message (discovery, memory, expression); the rest are loaded by the
        // model with discover_tools when it wants them, and stay once used in this conversation
        let runner = self.runner(smithContext, exposure: .forTurn(history: messages,
                                                         webSearchPossible: Self.toolsOn && APIKeys.provider(store.settings).hasWebSearch))
        // The system prompt is fixed for the conversation. What changes turn by turn (the
        // clock, the day's facts, safety rules, a one-off instruction) follows what they
        // said as a system message in the history, and stays there.
        let instructions = ConversationPromptSnapshot.resolve(previous: frozen, context: smithContext,
                                                               spoken: speak && !store.settings.muted)
        frozen = instructions
        // Their day in full only for a briefing or a greeting that offers one; talk is just talk
        let dayText = smithContext.dayText(full: false)
        var memorySent: String?
        if !SmithContext.personaSent {
            // For now only the clock goes with the message (runtime context, not a tool call); doses
            // and memory are reached through the tools. A one-off instruction (a greeting, a
            // briefing) is what the button asked for.
            // Memory: the opening block (the summary, open threads, meaningful moments, recent
            // conversations) with the first message of a conversation; the rest through the tool.
            if messages.last?["role"]?.string == "user" {
                var note = dayText
                if let stateNote { note += "\n\n" + stateNote }
                if SmithContext.assessmentOn { note += "\n\n" + ConversationState.reminder }
                if let turnInstruction { note += "\n\n" + turnInstruction }
                if let remembered = memoryForTurn(message: turns.last?.text ?? "", openingOnly: true) {
                    note += "\n\n" + remembered
                    memorySent = remembered
                }
                messages.append(["role": "system", "content": .string(note)])
            }
        } else if messages.last?["role"]?.string == "user" {
            let day = dayText
            // The day's facts only when they changed; otherwise just the time (the first line)
            let facts = day.split(separator: "\n", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
            var note = facts == lastDaySent ? String(day.split(separator: "\n", maxSplits: 1).first ?? "") : day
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
            if let remembered = memoryForTurn(message: turns.last?.text ?? "") {
                note += "\n\n" + remembered
                memorySent = remembered
            }
            messages.append(["role": "system", "content": .string(note)])
        }
        // Low: the quickest the models accept ("instant"), at the owner's request
        let request = ClaudeRequest(model: store.settings.model, maxTokens: 16000, effort: "low",
                                    system: instructions.blocks,
                                    messages: messages, tools: runner.toolDefinitions(webSearch: Self.toolsOn && APIKeys.provider(store.settings).hasWebSearch))
        let voice = self.voice
        let muted = store.settings.muted
        // Events arrive off the main thread; an ordered stream keeps sentences in order.
        let (events, sink) = AsyncStream<ChatEvent>.makeStream()
        let turnID = turns.last?.lineID
        let lastUser = turns.last?.text ?? ""
        // What goes to Claude for this reply, to show under it
        var sent = SentInfo(sentTo: APIKeys.provider(store.settings).name)
        if !lastReactionNotes.isEmpty { sent.parts.append(.init(title: "Your reactions", text: lastReactionNotes.joined(separator: "\n"))) }
        if !lastUser.isEmpty { sent.parts.append(.init(title: "Your message", text: lastUser)) }
        let earlier = max(0, messages.filter { $0["role"]?.string != "system" }.count - 1)
        if earlier > 0 { sent.parts.append(.init(title: "Earlier in this chat", text: "\(earlier) earlier message\(earlier == 1 ? "" : "s") in this conversation: what you said and Smith's replies.")) }
        sent.parts.append(.init(title: SmithContext.personaSent ? "Your day, from Chronicles" : "The time", text: dayText))
        if let memorySent { sent.parts.append(.init(title: "From Smith's memory", text: memorySent)) }
        if stateOn, let stateSent { sent.parts.append(.init(title: "Previous reading sent", text: stateSent.readable)) }
        // In safe mode a reply is held until it's been screened whole; otherwise each
        // sentence is checked on this device as it arrives, and the whole reply afterwards.
        let holdForScreening = safety.safeMode
        let reply = ReplyLine()
        let state = ReplyState()
        let present: (String) -> Void = { [weak self] sentence in
            guard let self else { return }
            // Shown like subtitles: as its audio starts (at once when muted or if speech can't play)
            let show = { [weak self] in
                guard let self, self.turns.last?.lineID == turnID, !state.withheld else { return }
                if state.firstShown == nil { state.firstShown = Date(); state.firstAudio = ContinuousClock.now }
                if let replyID = reply.id, let lineIndex = self.lines.firstIndex(where: { $0.id == replyID }) { self.lines[lineIndex].text += " " + sentence }
                else {
                    let line = ChatLine(who: .smith, text: sentence); reply.id = line.id; self.lines.append(line)
                    // A face chosen before the reply appeared shows now, beside it
                    if self.expressionWaits, let chosen = self.expression { self.expression = (chosen.kind, Date()); self.expressionWaits = false }
                }
                // A cue he wrote ("*smiles*", "*nods*"), or a plain yes or no to start, shows on his face as it is said
                if let cueExpression = OrbExpression.fromCue(sentence) ?? OrbExpression.fromWords(sentence) { self.express(cueExpression) }
                if let replyID = reply.id, let lineIndex = self.lines.firstIndex(where: { $0.id == replyID }) {
                    self.headline = self.lines[lineIndex].text
                    if let sent = reply.sent { self.lines[lineIndex].sent = sent }
                }
            }
            if state.speechRequested == nil { state.speechRequested = ContinuousClock.now }
            if speak && !muted { voice.speak(sentence, onStart: show) } else { show() }
        }
        let consumer = Task { @MainActor in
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
        do {
            // The gate on changing anything after reading the web lasts for the conversation:
            // it lifts when they themselves say yes
            state.began = Date(); state.started = ContinuousClock.now
            if spoken { state.voiceEnded = voice.voiceLastHeard; state.transcriptReady = voice.transcriptReady }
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
                result = try await runner.run(request, readTheWeb: webRead, personSaidYes: yes) { sink.yield($0) }
            }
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
            sent.parts += state.lookups.map { lookup in .init(title: Self.lookupTitle(lookup.0), text: lookup.1) }
            sent.parts.append(.init(title: "Never sent", text: "Journal entry text, money amounts, wellness notes, and anything you keep from AI in Chronicles. Smith's own instructions go along too; they hold nothing about you."))
            // How Smith read this turn (written before the reply, never shown in it): kept for the next
            if stateOn {
                let now = (stateSent ?? ConversationState()).updated(assessment: result.conversationState)
                conversationState = now
                // What he wrote, and the reading kept from it
                let turnTiming = result.timing
                let none = "(No assessment found this turn: the previous reading was carried."
                    + (turnTiming.toolStepsBeforeText > 0 ? " \(turnTiming.toolStepsBeforeText) tool step\(turnTiming.toolStepsBeforeText == 1 ? "" : "s") came before his first words." : "")
                    + " His text began, exactly as it arrived:)\n«" + turnTiming.rawStart + "»\n\nKept: "
                let wrote = result.conversationState.map { "Smith wrote: \($0)\n\nKept: " } ?? none
                sent.parts.append(.init(title: "Energy and receptivity, as Smith read this turn", text: wrote + now.readable))
            }
            // Where the time went, to weigh what the assessment costs before the first word
            var timing = result.timing.summary
            if let shown = state.firstShown {
                timing += "\nFirst words " + (speak && !muted ? "spoken" : "on screen") + ": \(Int(shown.timeIntervalSince(state.began) * 1000)) ms"
            }
            timing += Self.timeline(state, spoken: speak && !muted)
            sent.parts.append(.init(title: "Timing", text: timing))
            reply.sent = sent
            if let replyID = reply.id, let lineIndex = lines.firstIndex(where: { $0.id == replyID }) { lines[lineIndex].sent = sent }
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

    final class ReplyState {
        var all: [String] = []; var withheld = false; var lookups: [(String, String)] = []
        /// When the request went out, and when the first words appeared (as their audio started, when spoken).
        var began = Date(); var firstShown: Date?
        /// The turn's timeline on the monotonic clock: where the wait until Smith speaks goes.
        var voiceEnded: ContinuousClock.Instant?, transcriptReady: ContinuousClock.Instant?
        var started: ContinuousClock.Instant?, judgmentStarted: ContinuousClock.Instant?, judgmentResolved: ContinuousClock.Instant?
        var selected: ContinuousClock.Instant?, speechRequested: ContinuousClock.Instant?, firstAudio: ContinuousClock.Instant?
        var judgment: String?
    }

    /// Where the wait went, on the monotonic clock: from when they stopped speaking (or sent) to
    /// Smith's first audio. Steps that didn't happen this turn are left out.
    static func timeline(_ replyState: ReplyState, spoken: Bool) -> String {
        guard let start = replyState.voiceEnded ?? replyState.started else { return "" }
        func offsetText(_ instant: ContinuousClock.Instant?) -> String? {
            instant.map { reached in let elapsed = reached - start; return "\(Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)) ms" }
        }
        var lines: [String] = [""]
        // The two waits that matter: the one you feel, and the part the app is responsible for
        if spoken, let audio = replyState.firstAudio {
            if let end = replyState.voiceEnded { lines.append("End of speech → first audio: \(milliseconds(audio - end)) ms (includes the listening pause)") }
            if let ready = replyState.transcriptReady, replyState.voiceEnded != nil { lines.append("Transcript ready → first audio: \(milliseconds(audio - ready)) ms") }
        }
        lines.append("Timeline (from " + (replyState.voiceEnded != nil ? "when you stopped speaking" : "sending") + "):")
        if replyState.voiceEnded != nil, let offset = offsetText(replyState.transcriptReady) { lines.append("Transcript ready: \(offset)") }
        if let offset = offsetText(replyState.started) { lines.append("Reply started: \(offset)") }
        if let offset = offsetText(replyState.judgmentStarted) { lines.append("Judgment started: \(offset)") }
        if let offset = offsetText(replyState.judgmentResolved) { lines.append("Judgment resolved: \(offset)" + (replyState.judgment.map { " (\($0))" } ?? "")) }
        if let offset = offsetText(replyState.selected) { lines.append("Reply chosen: \(offset)") }
        if let offset = offsetText(replyState.speechRequested) { lines.append((spoken ? "Speech requested" : "First sentence ready") + ": \(offset)") }
        if spoken, let offset = offsetText(replyState.firstAudio) { lines.append("First audio: \(offset)") }
        return lines.count > 2 ? lines.joined(separator: "\n") : ""
    }

    private static func milliseconds(_ duration: Duration) -> Int { Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000) }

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
        case "medications": "Looked up: your medications"
        case "priorities": "Looked up: your priorities list"
        case "react": "Reacted to your message"
        case "discover_tools": "Finding the right tools"
        case "express": "Made a face"
        case "show_day_list": "Put today's list on the screen"
        case "reminders": "Reminders"
        default: "Did in Chronicles: " + tool.replacingOccurrences(of: "_", with: " ")
        }
    }

    /// A reply went somewhere harmful: it stops, isn't shown, and help appears instead.
    private func withhold(_ kind: RiskKind, reply: ReplyLine, state: ReplyState) {
        state.withheld = true
        voice.stopSpeaking()
        if let replyID = reply.id { lines.removeAll { $0.id == replyID } }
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
        case "medications": "Checking your medications…"
        case "react": "Reacting…"
        case "discover_tools": "Thinking"
        case "express": "Thinking"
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

    /// A rub on his tummy (the orb): he giggles there, and here brings up something new to talk
    /// about, a subject of his own. Only when nothing else is under way; never queued behind a reply.
    func booped() async {
        guard chronicles.isUnlocked, current == nil, !isThinking, safety.unavailableReason == nil else { return }
        chronicles.noteActivity()
        idleTimer?.invalidate()
        // An exchange of its own with no words of theirs, like the briefing: Stop and Delete act on it
        let note = ChatLine(who: .note, text: "Tummy rub")
        turns.append(Turn(lineID: note.id, messageCount: messages.count, text: "", isBriefing: true))
        messages.append(["role": "user", "content": "*rubs your tummy*"])
        lines.append(note)
        // A broad area to start from, so the subjects don't settle into the same few
        let spark = Self.topicSparks.randomElement() ?? "something you've been curious about"
        let instruction = "They rubbed your tummy (the orb on their screen) and you giggled. Bring up something new to talk "
            + "about, a subject of your own choosing rather than their day or their plans. If nothing better comes to you, "
            + "something to do with \(spark)."
        await runTurn { [self] in await respond(spoken: false, turnInstruction: instruction) }
    }

    /// Broad areas a subject after a tummy rub can start from.
    private static let topicSparks = [
        "space and the night sky", "the ocean", "where a word or a saying comes from", "food and cooking", "music",
        "an odd corner of history", "animals", "a hypothetical question", "a scientific puzzle", "art and artists",
        "an invention", "a faraway place", "the weather and the sky", "books and stories", "games and play",
        "the human body", "a mathematical curiosity", "buildings and cities", "plants and gardens",
        "a small mystery of everyday life", "films and television", "memory and dreams", "the future", "a skill worth learning",
    ]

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
        let smithContext = context()
        // Asked through Siri, perhaps not by them: it can look things up, not write or remember,
        // not list the tags on their journal entries or read out their media notes, and not
        // put anything in the chat on the screen
        let hidden: Set<String> = ["find_tags", "find_media", "show_day_list", "search_journal", "react", "express"]
        let runner = ChatRunner(transport: APIKeys.transport(store.settings),
                                tools: tools(smithContext, actions: false).filter { tool in !tool.changesData && !hidden.contains(tool.name) },
                                phraseGuard: PhraseGuard(phrases: store.settings.bannedPhrases))
        // The same screening as the chat: the classifier reads the question while the answer
        // is made, the safe rules apply if the open chat is under them, and the answer is
        // screened whole before a word of it is spoken
        let screen = Task { await safety.classify([(user: true, text: question)]) }
        let request = ClaudeRequest(model: store.settings.model, effort: "low", system: smithContext.stableBlocks(spoken: true) + (SmithContext.personaSent ? [SystemBlock(smithContext.dayText(full: false))] : []) + safety.extraRules,
                                    messages: [["role": "user", "content": .string(question)]],
                                    tools: runner.toolDefinitions(webSearch: Self.toolsOn && APIKeys.provider(store.settings).hasWebSearch))
        do {
            let answer = try await runner.run(request) { _ in }
            let risk = await screen.value
            if risk.minor { safety.lockForMinor(); return "Smith is for adults 18 and older." }
            if risk.isRisk { return worried }
            if await safety.harmfulKind(reply: answer.text, lastUser: question, failClosed: true) != nil { return worried }
            // Nothing is kept from it: no summary, no memories
            return answer.text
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
        let began = conversationBegan
        let notes = conversationNotes
        clearChat()
        let checkpoint = summaryID
        summaryID = nil
        guard transcript.contains(where: { $0["role"]?.string == "assistant" }) else { return }
        await wrapUp(transcript, replacing: checkpoint, startedAt: began, notes: notes)
    }

    private func wrapUp(_ transcript: [JSONValue], replacing earlier: UUID? = nil, startedAt: Date? = nil,
                        notes: Set<UUID>? = nil) async {
        let earlier = earlier ?? summaryID
        let name = CompanionName.resolved(store.settings.name)
        let began = startedAt ?? conversationBegan
        // An ongoing transcript can contain erased knowledge. It must not regenerate it
        // as a summary or a newly suggested note after a deletion in that conversation.
        guard !store.aboutYou.erased.contains(where: { $0.deletedAt >= began }) else { return }
        // Locked: the conversation stays where it is, in memory; nothing about it is sent anywhere
        guard store.settings.memoryEnabled, chronicles.isUnlocked else { return }
        // (The per-turn notes are Smith's own, not part of what was said)
        let transcript = transcript.filter { $0["role"]?.string != "system" }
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
        guard !store.aboutYou.erased.contains(where: { $0.deletedAt >= began }) else { return }
        // Only the summary: the memories themselves he formed during the conversation
        if !result.summary.isEmpty {
            // The summary records the notes of its conversation, so deleting one hides it (and only it)
            let drewOn = Array(notes ?? conversationNotes)
            // The same conversation keeps one summary, brought up to date
            if let earlier, store.conversations.contains(where: { $0.id == earlier }) {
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
    @ObservationIgnored private var maintaining = false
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
    @ObservationIgnored private var summaryRefreshing = false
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

    // MARK: home screen

    func refreshHeadline() {
        let hour = Calendar.current.component(.hour, from: Date())
        let name = store.snapshot?.displayName.map { ", \($0)" } ?? ""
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

    func dismissNoted(_ factID: UUID) { noted.removeAll { $0.id == factID } }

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
        let clearing: Bool = { if case .remove = action { true } else { false } }()
        guard store.settings.memoryEnabled || clearing else {
            return "Memory is off in Settings, so nothing was saved."
        }
        func named(_ reference: String) -> Fact? {
            guard let fact = store.aboutYou.find(reference), fact.category != .sensitive else { return nil }
            return fact
        }
        func tag(_ fact: Fact) -> String { "[\(AboutYouStore.shortID(fact))]" }
        func describe(_ fact: Fact) -> String {
            "\(tag(fact)) \"\(fact.text)\"" + (fact.allTags.isEmpty ? "" : " (" + fact.allTags.joined(separator: ", ") + ")")
        }
        /// Saved memories that already say much the same, said instead of saving a second copy.
        func already(_ save: MemoryTool.Save, companion: Bool) -> String? {
            // An event or a reflection is its own record even when it shares words with another
            let distinct = save.tags.contains { tag in EntryTags.same(tag, "event") || EntryTags.same(tag, "reflection") }
                || save.metadata.evidence == .reflection || save.supersedes != nil
            let candidates = distinct ? store.aboutYou.repeats(of: save.text) : store.aboutYou.similar(to: save.text)
            let same = candidates.filter { fact in
                fact.category != .sensitive && fact.aboutSmith == companion && !MemoryDigest.isPast(fact)
                    && (!distinct || (fact.metadata?.occurredAt == save.metadata.occurredAt
                        && AboutYouStore.plainTextMatches(fact.text, save.text)))
            }
            guard !same.isEmpty else { return nil }
            return "Not saved: already in memory, much the same: " + same.prefix(3).map(describe).joined(separator: "; ")
                + ". Use update with its id to extend or change it."
        }
        switch action {
        case .search(let query):
            return MemoryRecall.text(store: store.aboutYou, conversations: store.conversations, query)
        case .read(let references):
            return MemoryRecall.read(store: store.aboutYou, conversations: store.conversations, references: references)
        case .create(let save):
            var metadata = save.metadata
            var related: [UUID] = []
            for relatedRef in save.related {
                guard let relatedFact = named(relatedRef) else { return "No memory \(relatedRef). Search for existing records first." }
                related.append(relatedFact.id)
            }
            var replaced: Fact?
            if let reference = save.supersedes {
                guard let supersededFact = named(reference) else { return "No memory \(reference) to supersede. Search for existing records first." }
                replaced = supersededFact
                metadata.supersedesID = supersededFact.id
                if !related.contains(supersededFact.id) { related.append(supersededFact.id) }
            }
            if !related.isEmpty { metadata.relatedIDs = related }
            let companion = metadata.subject == .companion
            if metadata.subject == nil { metadata.subject = .user }
            if let same = already(save, companion: companion) { return same }
            let category: Fact.Category = companion ? .smith : .aboutYou
            let fact: Fact
            if save.explicit {
                fact = store.aboutYou.remember(save.text, category: category, metadata: metadata)
                noteWrite()
            } else {
                guard let newFact = store.aboutYou.note(save.text, category: category, day: today, metadata: metadata) else {
                    return store.aboutYou.paused ? "Automatic memory is off, so nothing was saved. (A memory they ask for is saved with explicit: true.)" : "Already known."
                }
                fact = newFact
            }
            store.aboutYou.setTags(fact.id, save.tags)
            if let replaced { store.aboutYou.supersede(replaced.id, by: fact.id) }
            let saved = store.aboutYou.facts.first { $0.id == fact.id } ?? fact
            noted.append(saved); conversationNotes.insert(saved.id)
            return "Saved \(describe(saved))." + (replaced.map { " \(tag($0)) is kept, marked superseded." } ?? "")
        case .update(let change):
            guard let fact = named(change.memoryID) else { return "No memory matches \(change.memoryID)." }
            let isEvent = fact.tagged("event") || fact.metadata?.kinds?.contains("episodic") == true
            if change.text != nil {
                guard change.metadata.evidence != .reflection, !isEvent else {
                    return "Keep the original event as it is. Save the later understanding as a new memory linked to it (create with related_ids)."
                }
                let stated = fact.metadata?.evidence == .explicit || fact.source == .addedByYou || fact.source == .editedByYou || fact.source == .saidInChat
                if stated && change.metadata.evidence != .explicit {
                    return "This memory is something they said. Save an inference as a separate memory, or update with evidence explicit when they corrected it."
                }
            }
            noteWrite()
            conversationNotes.insert(fact.id)
            var changeNotes: [String] = []
            if let text = change.text {
                let old = store.aboutYou.revise(fact.id, text: text) ?? fact.text
                changeNotes.append("\"\(old)\" is now \"\(text)\"")
            }
            if let tags = change.tags {
                store.aboutYou.setTags(fact.id, tags)
                changeNotes.append("tags: " + (tags.isEmpty ? "none" : tags.joined(separator: ", ")))
            }
            if let index = store.aboutYou.facts.firstIndex(where: { $0.id == fact.id }) {
                var revised = store.aboutYou.facts[index].metadata ?? MemoryMetadata()
                if let evidence = change.metadata.evidence { revised.evidence = evidence; changeNotes.append("evidence: \(evidence.rawValue)") }
                else if change.text != nil { revised.evidence = .observed }
                if let state = change.metadata.state { revised.state = state; changeNotes.append("state: \(state.rawValue)") }
                if let occurredAt = change.metadata.occurredAt { revised.occurredAt = occurredAt }
                store.aboutYou.facts[index].metadata = revised
                store.aboutYou.facts[index].updatedAt = Date()
            }
            return "Updated \(tag(fact)): " + changeNotes.joined(separator: "; ") + "."
        case .associate(let references):
            var ids: [UUID] = [], missing: [String] = []
            for reference in references { if let fact = named(reference) { ids.append(fact.id) } else { missing.append(reference) } }
            guard ids.count >= 2 else { return "Need two memories that exist to associate." + (missing.isEmpty ? "" : " Not found: " + missing.joined(separator: ", ") + ".") }
            noteWrite()
            let linkedCount = store.aboutYou.associate(ids)
            conversationNotes.formUnion(ids)
            return (linkedCount == 0 ? "Already linked." : "Linked \(ids.count) memories.") + (missing.isEmpty ? "" : " Not found: " + missing.joined(separator: ", ") + ".")
        case .remove(let references):
            noteWrite()
            var gone: [String] = [], missing: [String] = []
            for reference in references {
                if let fact = named(reference), store.aboutYou.delete(fact.id) != nil { gone.append(fact.text) } else { missing.append(reference) }
            }
            var reply = gone.isEmpty ? "Nothing removed." : "Removed \(gone.count): " + gone.map { "\"\($0)\"" }.joined(separator: "; ") + "."
            if !missing.isEmpty { reply += " Not found: " + missing.joined(separator: ", ") + "." }
            return reply
        }
    }

    func dismissConcernsToday() {
        store.updateLocalSettings { settings in for concern in concernsShown { settings.concerns.dismissed[concern.id] = today } }
    }

}

