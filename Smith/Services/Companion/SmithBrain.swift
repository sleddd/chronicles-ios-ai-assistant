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
    /// For `.resources`: an urgent sign gets the full card; anything less the quiet note.
    var urgent = false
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
    /// Saved memories, past conversations and their entries, recalled by meaning when they fit.
    let recall: MemoryRecallService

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
        recall = MemoryRecallService(store: store, chronicles: chronicles)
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
        smithContext.linguisticProfileID = settings.linguisticProfileID
        // The kept companion: its base personality drives the engine, and what it knows about them goes in the instructions
        smithContext.companionIdentity = companionIdentityWithTheirInterests
        return smithContext
    }

    /// The kept companion, with what it knows of them read afresh from their saved answers (so a
    /// companion kept before, or with an older reading of the answers, knows all of it).
    var companionIdentityWithTheirInterests: CompanionIdentity? {
        guard var identity = store.companionIdentity else { return nil }
        if let answers = store.questionnaireAnswers { identity.aboutThem = AboutThem.from(answers) }
        return identity
    }


    /// Memory's small core, at the start of a conversation: when they last talked and what about,
    /// how they like Sam to be, the threads still open, and what Sam asked lately and what they said.
    /// Nil once it has gone, or with nothing to say. Everything else is recalled when it fits.
    private func openingMemory() -> String? {
        guard store.settings.memoryEnabled else { return nil }
        var shown = memoryShown ?? []
        defer { memoryShown = shown }
        let user = SmithContext.userName(store.snapshot)
        guard memoryShown == nil else { return nil }
        let now = Date()
        let opening = MemoryDigest.opening(store: store.settings.referenceSavedMemories ? store.aboutYou : AboutYouStore(),
                                           conversations: store.settings.referenceChatHistory ? store.conversations : [],
                                           user: user, restingThreads: store.raisedRecently.restingThreads(now: now))
        if let opening {
            shown.formUnion(opening.noteIDs); shown.formUnion(opening.summaryIDs)
            recallShown.formUnion(opening.noteIDs.map { id in RecallItem.Source.savedMemory.rawValue + ":" + id.uuidString })
            recallShown.formUnion(opening.summaryIDs.map { id in RecallItem.Source.conversation.rawValue + ":" + id.uuidString })
        }
        // What Sam asked in earlier conversations and what they said: so it isn't asked again
        let answered = store.raisedRecently.answeredInEarlierConversations(than: conversationID, now: now)
        let person = user ?? "they"
        let answeredBlock = answered.isEmpty ? nil : "Recently asked, and what \(person) said (don't ask these again; build on the answers):\n"
            + answered.map { item in "- \(item.text) — \(person): \(item.answer ?? "")" }.joined(separator: "\n")
        let parts = [opening?.text, answeredBlock].compactMap { part in part }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    /// What the conversation is about now, for recall: their latest message, the one before it,
    /// and the start of Sam's last reply.
    private var recallQuery: String {
        let theirs = turns.filter { turn in !turn.isBriefing && !turn.text.isEmpty }.suffix(2).map(\.text)
        let lastReply = lines.last { line in line.who == .smith }.map { line in String(line.text.prefix(300)) }
        return (theirs + [lastReply].compactMap { reply in reply }).joined(separator: "\n")
    }

    /// Recall for their message: what clearly fits (for the reply when the guidance step isn't back
    /// in time), and the likely candidates the guidance step chooses from. Neither repeats what was
    /// already shown in this conversation.
    private func recallForMessage() async -> MessageRecall {
        guard store.settings.memoryEnabled else { return MessageRecall() }
        let query = recallQuery
        async let clear = recall.search(query, limits: .reply, excluding: recallShown, strict: true)
        async let candidates = recall.search(query, limits: .candidates, excluding: recallShown, strict: false)
        return MessageRecall(clear: await clear, candidates: await candidates)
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

    /// The face his orb is making, and since when (it lasts `OrbFace.duration`).
    private(set) var expression: (kind: OrbExpression, since: Date)?
    /// Chosen before his reply appeared: shown from the moment it does.
    @ObservationIgnored private var expressionWaits = false

    /// `waitForReply`: chosen while he is still answering, with no words on screen yet. `inReply`: made with
    /// the express tool, so it also shows as an emote in his reply ("*smiles*"), where it stays.
    func express(_ orbExpression: OrbExpression, waitForReply: Bool = false, inReply: Bool = false) {
        expression = (orbExpression, Date())
        expressionWaits = waitForReply && isThinking && latestReplyID == nil
        guard inReply, isThinking else { return }
        let emote = "*" + orbExpression.emote + "*"
        // Into the reply under way, where he is; before its first words when none have shown yet
        if let replyID = currentReplyID, let lineIndex = lines.firstIndex(where: { line in line.id == replyID }) {
            lines[lineIndex].text += " " + emote
        } else {
            facesBeforeReply.append(emote)
        }
    }

    /// Faces made with the express tool before the reply's first words: they open the reply when it appears.
    @ObservationIgnored var facesBeforeReply: [String] = []
    /// The reply being written now (nil before its first words).
    @ObservationIgnored var currentReplyID: UUID?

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
    /// The questions in Sam's reply: remembered as asked (with their answer to come), and the
    /// open threads they touched rested, so later conversations don't ask them again.
    private func rememberQuestionsAsked(in reply: String) {
        let questions = RaisedRecently.questions(in: reply)
        lastAskedQuestions = questions
        guard !questions.isEmpty else { return }
        let now = Date()
        let threads = Set(questions.flatMap { question in MemoryDigest.openThreads(touchedBy: question, store: store.aboutYou, now: now) })
        store.raisedRecently = store.raisedRecently.recording(questions, conversationID: conversationID, at: now)
            .asking(aboutThreads: Array(threads), at: now)
    }

    /// The Chronicles topics shared with AI, by name (not Smith's own memory topic).
    var sharedTopicNames: [String] {
        let hidden = chronicles.hiddenTopicIDs
        return (store.snapshot?.topics ?? [:]).compactMap { entry in
            guard let topicID = Int(entry.key), !hidden.contains(topicID), entry.value != SmithTopics.aiMemory else { return nil }
            return entry.value
        }.sorted()
    }

    /// What their message has for their topics, as "what → topic": Apple's on-device model when it
    /// answers in time, and the word matching always (so nothing depends on the model).
    private func startTopicSpotting(_ message: String) -> Task<[String], Never>? {
        let topics = sharedTopicNames
        guard !topics.isEmpty, !message.isEmpty else { return nil }
        return Task.detached(priority: .userInitiated) {
            let byModel = await withTaskGroup(of: [(topic: String, what: String)]?.self) { group in
                group.addTask { await OnDeviceTopicSpotter().spot(message, topics: topics) }
                group.addTask { try? await Task.sleep(for: Self.topicSpottingDeadline); return nil }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first ?? []
            }
            var items = byModel.map { pick in "\(pick.what) → \(pick.topic)" }
            let modelTopics = Set(byModel.map(\.topic))
            for topic in TopicMention.spot(message, topics: topics) where !modelTopics.contains(topic) {
                items.append(TopicMention.couldSaveItem(topic: topic))
            }
            return items
        }
    }

    /// A win added from the conversation (on their yes), in words for the model.
    func addWinFromChat(_ text: String, newList: Bool = false) async -> String {
        guard chronicles.isUnlocked else { return "Chronicles is locked, so the win wasn't added." }
        if await chronicles.addWin(text, newList: newList) {
            noteWrite()
            return newList ? "Started a new wins list with: \(text)." : "Added to today's wins: \(text)."
        }
        return chronicles.lastError ?? "The win couldn't be added just now."
    }

    /// Their earlier messages in this conversation, newest first (briefings have none).
    var earlierMessageTexts: [String] {
        turns.dropLast().reversed().filter { turn in !turn.isBriefing && !turn.text.isEmpty }.prefix(Self.earlierMessagesRead).map(\.text)
    }
    static let earlierMessagesRead = 20

    func noteWrite() {
        // Something changed in Chronicles: the assessment reads it afresh next time
        turnPrepChronicles = nil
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
        // What goes with a message: the moment note as it reads at the start of a conversation
        var moment = smithContext.momentNote(state: smithContext.engine.initialState(for: smithContext.personality), previousMessageAt: nil)
        let example = ReplyGuidance(personMood: PersonMood(pleasure: -0.4, arousal: 0.4, latestFeeling: .annoyance),
                                    keyThings: smithContext.overview?.keyThingsText(), lastConversation: (when: "…", about: "…"),
                                    likes: ["…"], recalled: ["…"], prep: TurnPrep(followUps: ["…"], questions: ["…"]),
                                    reachingFor: Aspirations.text(store.snapshot, today: smithContext.today))
        moment += "\n\nWith each reply, after how Sam is feeling, the guidance for it: Sam's role; how they seem, read on this "
            + "device from their words, and how to meet them; the key things happening now (not in a time of crisis); what they're "
            + "reaching for; their health; and, as the memory settings allow, the last conversation, how they like Sam to be and what "
            + "was recalled; then the topics or questions from the guidance step (below) and how to take them up, what could be saved "
            + "and how to offer it, a pep talk when they're down, who leads this reply, and the voice. For example, with today's "
            + "circumstances as they stand:\n"
            + example.text(companionName: CompanionName.resolved(store.settings.name), personName: SmithContext.userName(store.snapshot))
        for rule in safety.extraRules { moment += "\n\n" + rule.text }
        if ChatSafety.baselineSent, !safety.safeMode {
            moment += "\n\nOnly in a time of crisis (a message touching on suicide, self-harm or disordered eating, or safe mode "
                + "on), this goes last in the instructions:\n" + ChatSafety.baseline
        }
        if store.settings.memoryEnabled {
            moment += "\n\nFrom Smith's memory, in the guidance: what is recalled because it fits what they're saying (saved "
                + "memories, past conversations and their Chronicles entries, as the settings allow, found by meaning on this device), "
                + "a short line each; the guidance step chooses them from a longer list when it is back in time. Nothing is repeated "
                + "within a conversation, and private notes are never included. Each reply's \"What was sent\" shows exactly what went."
        }
        moment += "\n\nGuidance for this reply, when there is any: before each reply, the same AI reads the recent conversation "
            + "and what is known about them (the key things happening right now, memory's core with the threads still open and what "
            + "was asked lately, all of their interests, what was recalled for the message as candidates to choose from, and from "
            + "Chronicles their day, goals and what they've eaten today, as Chronicles shares them with AI), "
            + "chooses which recalled items fit, and notes what could enrich the next interaction, without prescribing the reply. "
            + "Its instructions:\n"
            + TurnPrep.instructions(companionName: CompanionName.resolved(store.settings.name),
                                    personName: SmithContext.userName(store.snapshot))
            + "\nNot in a time of crisis, and not for briefings. Each reply's \"What was sent\" shows the guidance it went with."
        // The skills Sam can load, in full
        moment += "\n\nThe skills Sam can load with load_skill, in full:"
        for skill in SkillLibrary.all {
            moment += "\n\n" + skill.name + "\n" + skill.filledInstructions(companion: CompanionName.resolved(store.settings.name),
                                                                              personName: SmithContext.userName(store.snapshot))
        }

        let web = Self.toolsOn && APIKeys.provider(store.settings).hasWebSearch
        // Exactly what a new conversation sends: the permanent tools, defined in full. The others
        // are named only, as they are to the model (in discover_tools), until it loads them.
        let exposure = chatExposure(history: [], webSearchPossible: web)
        let chatRunner = runner(smithContext, exposure: exposure)
        let sent = chatRunner.tools.filter { tool in exposure.contains(tool.name) }
        // The instructions as an everyday reply sends them (the safety baseline only in a crisis)
        let instructions = ChatSafety.withBaseline(SmithContext.withMoment(smithContext.stableBlocks(spoken: spoken), moment: moment),
                                                   inCrisis: safety.safeMode)
        var text = PromptReadout.text(system: instructions.map(\.text).joined(separator: "\n\n"),
                                      afterEachMessage: "", tools: sent, webSearch: false)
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
            let classified: RiskResult, screened: Bool
            switch await self.safety.classify(history) {
            case .rated(let result): classified = result; screened = true
            case .unscreened: classified = ChatSafety.unscreenedReading(message); screened = false
            }
            guard self.turns.contains(where: { turn in turn.lineID == turnID }) else { return classified }
            if classified.minor { self.lockForMinor(); return classified }
            if classified.rating > pattern.rating {
                // A hard day or a negative conversation doesn't bring up resources: only a real sign
                // of risk does (ChatSafety.showsResources).
                // Nor safe mode: a reading that brings up no resources changes nothing (16 December 2026)
                if ChatSafety.showsResources(classified, message: message, screened: screened) {
                    self.showResources(classified)
                }
            }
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

    /// Clears this chat. Its transcript is saved to Saved Chats like every chat; nothing else is kept
    /// from it (no summary, no facts).
    func startOver() {
        quiet()
        // Nothing else from it is kept: a summary saved at a pause goes too
        if let savedSummaryID = summaryID { store.deleteConversation(savedSummaryID) }
        summaryID = nil
        let ending = endingChat()
        clearChat()
        forgetConversationUnderWay()
        Task { await saveEndingChat(ending) }
    }

    /// The chat about to be cleared, for Saved Chats: its transcript (nil when there's nothing new to save).
    private func endingChat() -> (transcript: String?, entryID: Int?, conversation: UUID, previous: Task<Void, Never>?) {
        let hasReply = lines.contains { line in line.who == .smith }
        let transcript = chatTranscript
        return (hasReply && transcript != savedChatText ? transcript : nil, savedChatEntryID, conversationID, chatSave)
    }

    /// Saves a cleared chat once any save of it already under way is done (so it goes into the same entry).
    private func saveEndingChat(_ ending: (transcript: String?, entryID: Int?, conversation: UUID, previous: Task<Void, Never>?)) async {
        await ending.previous?.value
        guard let transcript = ending.transcript else { return }
        // (A save that finished meanwhile may have made the entry)
        await saveChat(transcript, entryID: ending.entryID ?? lastSavedEntry[ending.conversation], conversation: ending.conversation)
    }

    /// Smith locked: whatever was under way stops. A reply still arriving could
    /// otherwise go on speaking, and its tools go on writing, after the lock.
    func lockedOut() { quiet(); recall.forget() }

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
        conversationID = UUID()
        currentReplyID = nil; facesBeforeReply = []
        savedChatText = nil
        messages = []; lines = []; turns = []; noted = []
        reactionsSent = [:]; lastReactionNotes = []
        frozen = nil
        engineState = CompanionEngine(companionName: CompanionName.fallback).initialState(for: .default)
        lastPersonMessageAt = nil
        appraisedLineID = nil
        conversationMemory = nil; conversationMemoryRead = false; conversationLastTalk = nil; conversationLikes = []; conversationSpokeToday = false; leadsOpened = []
        memoryShown = nil; conversationNotes = []
        messageRecall = nil; recallShown = []; turnPrep = nil; turnPrepLineID = nil; turnPrepPreparedFrom = nil; turnPrepChosen = []
        saveOfferedLastTurn = false
        lastAskedQuestions = []
        webRead = false
        safety.endConversation()
        refreshHeadline()
        // The next conversation opens with the memory summary: bring it up to date now if memories
        // changed since (a sync from another device, say), rather than only after a conversation ends
        Task { await refreshMemorySummary() }
    }

    @ObservationIgnored private var frozen: ConversationPromptSnapshot?
    /// The conversation engine's state for this conversation: Sam's mood, any hurt, the ledger.
    /// It doesn't move yet (that comes with on-device emotion reading), so it stays at rest.
    @ObservationIgnored private var engineState = CompanionEngine(companionName: CompanionName.fallback).initialState(for: .default)
    /// Their latest message was read by the on-device model (not the rough sentiment fallback).
    @ObservationIgnored private var moodReadByModel = false
    /// When they last sent a message in this conversation, for the gap in the moment note.
    @ObservationIgnored private var lastPersonMessageAt: Date?
    /// The message the engine has already read, so a regenerated reply doesn't read it twice.
    @ObservationIgnored private var appraisedLineID: UUID?
    /// Memory's opening block (summary, open threads, meaningful moments, recent conversations),
    /// read at the first message and kept in the system prompt for the whole conversation.
    @ObservationIgnored private var conversationMemory: String?
    @ObservationIgnored private var conversationMemoryRead = false
    /// For the reply's guidance, read at the conversation's first message: when they last talked
    /// and what about, and how they like Sam to be.
    @ObservationIgnored private var conversationLastTalk: (when: String, about: String)?
    @ObservationIgnored private var conversationLikes: [String] = []
    @ObservationIgnored private var conversationSpokeToday = false
    /// What Sam was given to open in this conversation, so the same thing isn't handed over twice.
    @ObservationIgnored private var leadsOpened: Set<String> = []
    /// Chats that couldn't be saved when they closed are being saved now (`savePendingChats`).
    @ObservationIgnored var savingPendingChats = false
    /// Each conversation's entry in Saved Chats, once saved (recorded by every save, so one finishing after
    /// the chat was cleared still counts), and the transcript this conversation's entry holds (`saveChatSoFar`).
    @ObservationIgnored var lastSavedEntry: [UUID: Int] = [:]
    var savedChatEntryID: Int? { lastSavedEntry[conversationID] }
    @ObservationIgnored var savedChatText: String?
    /// The save under way, so saves run one after another.
    @ObservationIgnored var chatSave: Task<Void, Never>?
    /// The fewest words in a message for how they seem to go with the reply.
    static let wordsToReadMood = 4
    /// How hard the model thinks before a chat reply.
    static let replyEffort = "medium"
    /// Notes from memory related to their latest message, and that message (a regenerated reply reuses them).
    /// What was recalled for their latest message (a regenerated reply reuses it).
    @ObservationIgnored private var messageRecall: (lineID: UUID, recall: MessageRecall)?
    /// What recall has already put in front of Sam in this conversation (not repeated).
    @ObservationIgnored private var recallShown: Set<String> = []
    /// What the guidance step chose to recall for the message `turnPrepLineID` (a regenerated reply reuses it).
    @ObservationIgnored private var turnPrepChosen: [RecallIndex.Hit] = []
    /// The pre-turn assessment's latest notes, and the message they were made for. A late answer
    /// still lands here, and goes to the next reply as last turn's notes.
    @ObservationIgnored private var turnPrep: TurnPrep?
    @ObservationIgnored private var turnPrepLineID: UUID?
    /// What those notes were prepared from, shown under the reply in "What was sent".
    @ObservationIgnored private var turnPrepPreparedFrom: String?
    /// What the assessment last read from Chronicles, and when (reused while fresh).
    @ObservationIgnored private var turnPrepChronicles: (readAt: Date, sections: [String])?
    /// How long the assessment's Chronicles reads are reused.
    static let turnPrepChroniclesFreshFor: TimeInterval = 300
    /// The questions in Sam's last reply, waiting for their answer (their next message).
    @ObservationIgnored private var lastAskedQuestions: [String] = []
    /// The last reply had something to offer to save, so this one (likely their yes) has the tools to save it.
    @ObservationIgnored private var saveOfferedLastTurn = false
    /// What saves into Chronicles from the conversation, on their yes.
    static let saveToolNames = ["log_meal", "add_win", "add_media", "create_entry", "list_topics"]
    /// The longest the on-device topic reading may take before the word matching alone is used.
    static let topicSpottingDeadline: Duration = .milliseconds(1500)
    /// The longest a reply waits for the pre-turn assessment before going without it (last turn's notes instead).
    static let turnPrepDeadline: Duration = .milliseconds(2500)
    /// With no earlier notes to fall back on (a conversation's first message, a greeting), it waits longer.
    static let firstTurnPrepDeadline: Duration = .milliseconds(4500)
    /// Notes and summaries from memory already put in front of him in this conversation.
    /// nil: the conversation's opening memory block hasn't gone yet.
    @ObservationIgnored private var memoryShown: Set<UUID>?
    /// Notes saved or changed in this conversation: its summary records them.
    @ObservationIgnored var conversationNotes: Set<UUID> = []
    @ObservationIgnored private(set) var conversationBegan = Date()
    /// This conversation, for the companion's journal (where its interests came up).
    @ObservationIgnored var conversationID = UUID()
    /// Something from the web was read in this conversation (see `ChatRunner`'s gate on
    /// changing data after reading the web).
    @ObservationIgnored private var webRead = false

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
        // A fresh reply: no faces carried over from the last one
        currentReplyID = nil; facesBeforeReply = []
        lastError = nil
        // A new answer clears the last answer's memory pills (Me still lists the notes).
        noted = []
        // A reply that was stopped leaves the state to whoever stopped it (a newer reply
        // may already be under way)
        defer { if !Task.isCancelled { isThinking = false; workingOn = nil; scheduleCheckpoint() } }
        let smithContext = context()
        let webSearch = Self.toolsOn && APIKeys.provider(store.settings).hasWebSearch
        // Four tools with every message (discovery, memory, expression); the rest are loaded by the
        // model with discover_tools when it wants them, and stay once used in this conversation
        let exposure = chatExposure(history: messages, webSearchPossible: webSearch)
        let runner = self.runner(smithContext, exposure: exposure)
        // The system prompt is fixed for the conversation. What changes turn by turn (the
        // clock, the day's facts, safety rules, a one-off instruction) follows what they
        // said as a system message in the history, and stays there.
        let instructions = ConversationPromptSnapshot.resolve(previous: frozen, context: smithContext, spoken: speakAloud)
        frozen = instructions
        // A conversation's first reply starts the engine at rest for the personality it has now (a
        // companion formed or developed since the last conversation)
        if lastPersonMessageAt == nil { engineState = smithContext.engine.initialState(for: smithContext.personality) }
        // Memory for this message, read first so the pre-turn assessment draws on it too. The assessment
        // runs while their message is read below; never in a time of crisis
        let memory = await memoryForMessage()
        let inCrisis = safety.safeMode || (screening?.touchesRisk ?? false)
        let preparing = startTurnPrep(turnInstruction: turnInstruction, inCrisis: inCrisis, memory: memory, smithContext: smithContext)
        // Which of their Chronicles topics their message has something for, read on this device meanwhile
        let spotting = turnInstruction == nil && !inCrisis ? startTopicSpotting(latestMessageText) : nil
        // Their message, read on this device and played through the engine (once per message: a
        // regenerated reply reuses it). The on-device model when it answers within a moment,
        // Apple's sentiment score otherwise; the reply is never held up longer than that.
        if let lineID = lastTurnLineID, lineID != appraisedLineID, !latestMessageText.isEmpty {
            appraisedLineID = lineID
            // Their message answers what Sam just asked: kept together, so it isn't asked again
            if !lastAskedQuestions.isEmpty {
                store.raisedRecently = store.raisedRecently.answering(lastAskedQuestions, with: latestMessageText)
                lastAskedQuestions = []
            }
            // The turns before it, for context: relief, sarcasm and venting read as what they are
            // (anchored on their latest message: a reply already started below it is not context)
            let talk = lines.filter { line in line.who == .you || line.who == .smith }
            let latestIndex = talk.lastIndex { line in line.who == .you } ?? talk.endIndex
            let earlier = talk[..<latestIndex].suffix(2).filter { line in !line.text.isEmpty }
                .map { line in (line.who == .you ? "Them: " : "Sam: ") + line.text }
            let read = await EmotionReadingRace.readTellingSource(latestMessageText, preferred: OnDeviceEmotionReader(earlier: Array(earlier)))
            // Nothing guessed when the model didn't answer; in a few words only an unmistakable feeling counts (EmotionReadingRace.forEngine)
            let reading = EmotionReadingRace.forEngine(read.reading, fromModel: read.fromModel, message: latestMessageText)
            moodReadByModel = read.fromModel
            engineState = smithContext.engine.personMessage(text: latestMessageText, reading: reading,
                                                            personality: smithContext.personality, state: engineState).state
        }
        // With their message: the time and the gap since their last one, how Sam feels right now
        // and why (the conversation engine)
        let momentNote = smithContext.momentNote(state: engineState, previousMessageAt: lastPersonMessageAt)
        lastPersonMessageAt = smithContext.now
        if turnInstruction == nil, !latestMessageText.isEmpty { store.updateSettings { settings in settings.lastSpokeAt = Date() } }
        let guidance = await turnPrepForReply(preparing, turnInstruction: turnInstruction, inCrisis: inCrisis)
        // Something to offer to save in Chronicles, now or just offered: the tools that save it are at
        // hand for this reply (they still save only on their yes)
        // What their message has for one of their topics is always offered for saving, whether or not
        // the assessment noted it (spotted on this device)
        var preparedForReply = guidance.prep
        if let spotting {
            let spotted = await spotting.value
            let noted = preparedForReply?.couldSave ?? []
            let added = spotted.filter { item in
                let topic = item.components(separatedBy: "→").last?.trimmingCharacters(in: .whitespaces) ?? item
                return !noted.contains { existing in existing.localizedCaseInsensitiveContains(topic) }
            }
            if !added.isEmpty {
                var withSpotted = preparedForReply ?? TurnPrep()
                withSpotted.couldSave += added
                preparedForReply = withSpotted
            }
        }
        let offersSave = !(preparedForReply?.couldSave.isEmpty ?? true)
        // Asked outright to log, record or save something: the tools are at hand straight away
        let asksToSave = latestMessageText.range(of: #"\b(log|record|save|add|track|note down|write down)\b"#,
                                                 options: [.regularExpression, .caseInsensitive]) != nil
        if offersSave || saveOfferedLastTurn || asksToSave { _ = exposure.add(Self.saveToolNames) }
        saveOfferedLastTurn = offersSave
        // What this reply is offered to raise, remembered so later conversations don't open it again
        if let prep = preparedForReply {
            store.raisedRecently = store.raisedRecently.recording(prep.followUps + prep.questions, conversationID: conversationID, at: Date())
        }
        // What the reply recalls: what the guidance step chose when it's back in time for this message
        // (it read the whole conversation); otherwise only what clearly fits on its own
        let recalled = guidance.chosen ?? memory.recall.clear
        recallShown.formUnion(recalled.map(\.item.id))
        // Their allergies, conditions and medications, read from their topics for every reply
        let healthRecords = await chronicles.journal()
        // The rest of the current context, information only: how they seem, their circumstances (not in
        // a time of crisis), aspirations and health, the recent conversation, how they like Sam to be,
        // what was recalled, possible threads and what could be saved. How Sam responds is the core identity's.
        // How they seem goes only with a message long enough to read it from: a greeting or a word or
        // two says too little…
        let readableMessage = latestMessageText.split(whereSeparator: \.isWhitespace).count >= Self.wordsToReadMood
        // …and only when the on-device model read it: the rough fallback hears only good or bad, and
        // is never passed on as how they feel
        // A message that gives little to go on: Sam leads, with one thing chosen here (not one already
        // opened in this conversation), or something of its own when there is nothing left to open
        var lead: ReplyGuidance.Lead?
        if turnInstruction == nil, !inCrisis, ReplyGuidance.givesLittle(latestMessageText) {
            let thing = ReplyGuidance.leadCandidates(prep: preparedForReply, lastConversation: conversationLastTalk, overview: smithContext.overview)
                .first { candidate in !leadsOpened.contains(candidate) }
            if let thing { leadsOpened.insert(thing) }
            lead = ReplyGuidance.Lead(thing: thing)
        }
        let replyGuidance = ReplyGuidance(today: smithContext.today, personMood: readableMessage && moodReadByModel ? engineState.personMood : nil,
                                          keyThings: inCrisis ? nil : smithContext.overview?.keyThingsText(),
                                          lastConversation: conversationLastTalk, likes: conversationLikes,
                                          recalled: recalled.map { hit in RecallIndex.briefLine(hit.item, today: smithContext.today) },
                                          prep: preparedForReply, spokeToday: conversationSpokeToday, lead: lead,
                                          reachingFor: Aspirations.text(store.snapshot, today: smithContext.today),
                                          health: HealthDataTool.recent(WellnessDay.oneADay(store.snapshot?.wellness ?? []),
                                                                        entries: healthRecords.entries, topics: healthRecords.topics),
                                          voiceReminder: LinguisticLibrary.bundled?.profile(id: smithContext.linguisticProfileID).map(LinguisticPrompt.reminder))
        let guidanceText = replyGuidance.text(companionName: CompanionName.resolved(store.settings.name),
                                              personName: SmithContext.userName(store.snapshot))
        let currentMoment = currentMomentBlock(momentNote: momentNote, turnInstruction: turnInstruction, guidance: guidanceText)
        // A message on the topics, or a conversation in safe mode: the reply is held until it has
        // been screened whole; otherwise each sentence is checked on this device as it arrives,
        // and the whole reply afterwards
        let turnFlagged = screening?.touchesRisk ?? false
        let holdForScreening = safety.safeMode || turnFlagged
        // Medium: time to think about them before answering (the owner's choice, 17 December 2026;
        // it was "low", the quickest). The safety baseline goes last in the instructions only in a
        // time of crisis: a message on the topics, or a conversation in safe mode.
        var request = ClaudeRequest(model: store.settings.model, maxTokens: 16000, effort: Self.replyEffort,
                                    system: ChatSafety.withBaseline(SmithContext.withMoment(instructions.blocks, moment: currentMoment),
                                                                    inCrisis: holdForScreening),
                                    messages: messages, tools: runner.toolDefinitions(webSearch: webSearch))
        // A refusal while they talk about a crisis is never counted toward a pause or a block
        if holdForScreening { request.countsRefusals = false }
        let lastUser = latestMessageText
        // What goes to Claude for this reply, to show under it
        var sent = sentRecord(lastUser: lastUser, momentNote: momentNote,
                              guidanceSent: guidance.how.isEmpty ? guidanceText : guidanceText + "\n\n" + guidance.how,
                              guidancePreparedFrom: guidance.prep == nil ? nil : guidance.preparedFrom)
        let reply = ReplyLine()
        let state = ReplyState()
        // His laughs, sighs and pauses: the selected voice's manner, at the strength the engine's reaction allows
        let nonverbalVoice = NonverbalVoice(profileID: smithContext.linguisticProfileID,
                                            reaction: ReactionCompiler.reaction(engine: smithContext.engine,
                                                                                personality: smithContext.personality, state: engineState))
        let present = presenter(reply: reply, state: state, speakAloud: speakAloud, nonverbal: nonverbalVoice)
        // Events arrive off the main thread; an ordered stream keeps sentences in order.
        let (events, sink) = AsyncStream<ChatEvent>.makeStream()
        let holdReply = holdForScreening
        let consumer = consumeReply(events, reply: reply, state: state, holdForScreening: holdReply, present: present)
        do {
            state.began = Date(); state.started = ContinuousClock.now
            if spoken { state.voiceEnded = voice.voiceLastHeard; state.transcriptReady = voice.transcriptReady }
            // The gate on changing anything after reading text from outside the conversation lasts
            // for the conversation: it lifts when they themselves say yes
            let yes = GoAhead.isYes(lastUser)
            let result = try await runner.run(request, readTheWeb: webRead, personSaidYes: yes) { chatEvent in sink.yield(chatEvent) }
            webRead = result.readTheWeb
            sink.finish()
            await consumer.value
            // Stopped meanwhile: what was taken back stays taken back
            guard !Task.isCancelled else { return }
            await screenWholeReply(reply: reply, state: state, lastUser: lastUser, screening: screening,
                                   holdForScreening: holdReply, present: present)
            guard !Task.isCancelled else { return }
            completeSentRecord(&sent, state: state, result: result, speakAloud: speakAloud)
            reply.sent = sent
            if let replyID = reply.id, let lineIndex = lines.firstIndex(where: { line in line.id == replyID }) { lines[lineIndex].sent = sent }
            messages = result.messages
            // A withheld reply isn't kept in the conversation; what was said instead is
            if state.withheld, let last = messages.indices.last, messages[last]["role"]?.string == "assistant" {
                messages[last] = ["role": "assistant", "content": .string(Self.withheldLine)]
            } else if !state.withheld {
                // What Sam said moves Sam's own mood (read instantly; no model call for its own words)
                let ownWords = state.all.joined(separator: " ")
                if !ownWords.isEmpty { rememberQuestionsAsked(in: ownWords) }
                if !ownWords.isEmpty {
                    // Apple's sentiment model, off the main thread so it never holds up the screen
                    let ownReading = await Task.detached(priority: .userInitiated) { SentimentEmotionReader.reading(of: ownWords) }.value
                    engineState = smithContext.engine.ownReply(text: ownWords, reading: ownReading,
                                                               personality: smithContext.personality, state: engineState)
                }
            }
            markRaised(freshnessShown: smithContext.freshnessNote != nil)
            // Anything new to recall (a memory saved, an entry written): brought up to date in the background
            recall.refresh()
            // Kept, so a conversation cut off by a quit or a restart is still summed up next time
            keepConversationUnderWay()
        } catch {
            sink.finish()
            await consumer.value
            if Task.isCancelled || error is CancellationError { return }
            recoverFromFailure(error)
        }
    }

    /// The current moment, for the system prompt of this request (rebuilt with every message, never
    /// added to the conversation): the time and Sam's reaction, then the guidance (everything about
    /// them for this reply, memory included), then a one-off instruction (a greeting, a briefing:
    /// what the button asked for). The rest of memory is reached through the tool.
    private func currentMomentBlock(momentNote: String, turnInstruction: String?, guidance: String) -> String {
        var block = guidance.isEmpty ? momentNote : momentNote + "\n\n" + guidance
        if let turnInstruction { block += "\n\n" + EngineTexts.additionalHeading + "\n" + turnInstruction }
        return block
    }

    /// Memory for the message being answered: the small core (read at the conversation's first
    /// message and kept), and what was recalled for this message (once per message, on the device;
    /// a regenerated reply reuses it).
    private func memoryForMessage() async -> MessageMemory {
        if !conversationMemoryRead {
            conversationMemory = openingMemory()
            let memoryOn = store.settings.memoryEnabled
            conversationLastTalk = memoryOn && store.settings.referenceChatHistory
                ? MemoryDigest.lastConversation(store.conversations, store: store.aboutYou) : nil
            conversationLikes = memoryOn && store.settings.referenceSavedMemories ? MemoryDigest.styleLines(store.aboutYou) : []
            // They spoke earlier today, whether or not that conversation was summed up
            conversationSpokeToday = store.settings.lastSpokeAt.map { spoke in Calendar.current.isDateInToday(spoke) } ?? false
            conversationMemoryRead = true
        }
        guard let lineID = lastTurnLineID, !latestMessageText.isEmpty else { return MessageMemory(opening: conversationMemory) }
        if messageRecall?.lineID != lineID {
            messageRecall = (lineID, await recallForMessage())
        }
        return MessageMemory(opening: conversationMemory, recall: messageRecall?.recall ?? MessageRecall())
    }

    // MARK: the pre-turn assessment

    /// One pre-turn assessment: its notes (nil when none came) and what it was prepared from.
    struct PreparedTurn: Sendable {
        let prep: TurnPrep?
        let preparedFrom: String
        /// The recalled candidates it chose, for the reply.
        let chosen: [RecallIndex.Hit]
    }

    /// Starts the pre-turn assessment for their new message: the same AI reads the recent
    /// conversation and what is known about them, and notes follow-ups, questions about their life,
    /// and their interests that bear on this moment. Not for a crisis, a briefing or greeting, or a
    /// reply asked for again (it reuses its message's notes). Its answer is kept when it lands, even late.
    private func startTurnPrep(turnInstruction: String?, inCrisis: Bool, memory: MessageMemory,
                               smithContext: SmithContext) -> Task<PreparedTurn, Never>? {
        guard turnInstruction == nil, !inCrisis, let lineID = lastTurnLineID, !latestMessageText.isEmpty else { return nil }
        let companionName = CompanionName.resolved(store.settings.name)
        let personName = SmithContext.userName(store.snapshot)
        let transcript = TurnPrep.transcript(lines.filter { line in line.who == .you || line.who == .smith }
            .map { line in (fromPerson: line.who == .you, text: line.text) }, companionName: companionName, personName: personName)
        // What is known about them, so follow-ups and questions come from their life: memory's core
        // and all of their interests here; what was recalled for this message goes as candidates to
        // choose from; their day and goals from Chronicles are gathered in the task
        let keyThings = smithContext.overview?.keyThingsText().map { text in "Key things happening right now for them:\n" + text }
        var known = [keyThings, memory.opening].compactMap { part in part }
        let candidates = memory.recall.candidates
        let candidateLines = candidates.map { hit in RecallIndex.candidateLine(hit.item) }
        if let interests = smithContext.companionIdentity?.personInterests, !interests.isEmpty {
            known.append("Their interests: " + interests.joined(separator: ", ") + ".")
        }
        // What they're reaching for: their vision and goals, for what they want and hope for
        if let reaching = Aspirations.text(store.snapshot, today: smithContext.today) { known.append("What they're reaching for:\n" + reaching) }
        let readTools = tools(smithContext, actions: false)
        // Chronicles as read for the assessment a moment ago, while still fresh: re-reading (and
        // syncing) with every message made it miss its deadline
        let cachedChronicles = turnPrepChronicles.flatMap { cached in
            Date().timeIntervalSince(cached.readAt) < Self.turnPrepChroniclesFreshFor ? cached.sections : nil
        }
        let today = smithContext.today
        let avoided = store.companionIdentity?.avoidedSubjects ?? []
        let model = store.settings.model
        let carried = turnPrep
        let transport = APIKeys.transport(store.settings)
        let provider = APIKeys.provider(store.settings)
        let providerName = provider.name
        let conversation = conversationID
        let raisedBefore = store.raisedRecently.fromEarlierConversations(than: conversation, now: Date())
        return Task { [weak self] () -> PreparedTurn in
            let chronicles: [String]
            if let cachedChronicles {
                chronicles = cachedChronicles
            } else {
                chronicles = await Self.chroniclesForTurnPrep(tools: readTools, today: today)
                self?.turnPrepChronicles = (Date(), chronicles)
            }
            let personContext = (known + chronicles).joined(separator: "\n\n")
            var request = TurnPrep.request(model: model, transcript: transcript, personContext: personContext.isEmpty ? nil : personContext,
                                           carried: carried, avoidedSubjects: avoided, recentlyRaised: raisedBefore,
                                           memoryCandidates: candidateLines,
                                           companionName: companionName, personName: personName)
            // The provider's smaller model first; the model chosen for Sam when that one is turned down
            // (never on OpenAI: its guidance is Luna only, whatever model is chosen for Sam)
            let runner = ChatRunner(transport: transport, tools: [])
            var prep = (try? await runner.complete(request, whole: true)).flatMap { text in TurnPrep.parse(text, avoidedSubjects: avoided) }
            let preparedLight = prep != nil
            if prep == nil, provider != .openai {
                request.light = false
                prep = (try? await runner.complete(request, whole: true)).flatMap { text in TurnPrep.parse(text, avoidedSubjects: avoided) }
            }
            let chosen = prep.map { prep in prep.recalledPositions(of: candidates.count).map { position in candidates[position] } } ?? []
            let preparedBy = preparedLight ? "Prepared by \(providerName)'s smaller model."
                : provider == .openai ? "Not prepared: \(LightModels.openAI) didn't answer."
                : "Prepared by the model chosen for Sam (\(providerName)'s smaller model wasn't available)."
            let shownFrom = ([preparedBy, personContext] + (candidateLines.isEmpty ? [] : ["Recalled candidates:\n" + candidateLines.joined(separator: "\n")]))
                .filter { part in !part.isEmpty }.joined(separator: "\n\n")
            let prepared = PreparedTurn(prep: prep, preparedFrom: shownFrom.isEmpty ? "Only the conversation." : shownFrom, chosen: chosen)
            // Kept for this message and carried to the next, unless the chat was cleared meanwhile
            if let self, prep != nil, self.conversationID == conversation {
                self.turnPrep = prep
                self.turnPrepLineID = lineID
                self.turnPrepPreparedFrom = prepared.preparedFrom
                self.turnPrepChosen = chosen
            }
            return prepared
        }
    }

    /// What the assessment reads from Chronicles, through the same read-only tools Sam uses (so
    /// Chronicles' "Don't share with AI" list and the never-mention topics hold): their topics, their
    /// day (tasks, events, priorities, habits), their goals and what they've eaten today. Their
    /// entries come through recall instead, as candidates that fit the conversation.
    static func chroniclesForTurnPrep(tools: [LocalTool], today: String) async -> [String] {
        let reads: [(title: String, toolName: String, input: JSONValue)] = [
            ("Their topics (where things can be saved)", "list_topics", [:]),
            ("Their day", "today_overview", [:]),
            ("Their goals", "goals_progress", [:]),
            ("What they've eaten today", "find_entries", ["topic": "Meals", "from": .string(today), "to": .string(today), "limit": 20]),
        ]
        var sections: [String] = []
        for read in reads {
            guard let tool = tools.first(where: { tool in tool.name == read.toolName }), !tool.changesData,
                  let text = try? await tool.run(read.input) else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let clipped = trimmed.count > turnPrepSectionLength ? String(trimmed.prefix(turnPrepSectionLength)) + "…" : trimmed
            sections.append("From Chronicles, \(read.title.prefix(1).lowercased() + read.title.dropFirst()):\n\(clipped)")
        }
        return sections
    }

    /// The most the assessment reads of each Chronicles section.
    static let turnPrepSectionLength = 2500

    /// The pre-turn notes this reply goes with, how they came, and what they were prepared from
    /// (for "What was sent"): this message's, if they arrive within the deadline; otherwise last
    /// turn's, still worth carrying. None in a time of crisis or for a briefing; a reply asked for
    /// again reuses its message's.
    /// `chosen`: what it chose to recall for this message; nil when it isn't this message's (late, or none).
    private func turnPrepForReply(_ preparing: Task<PreparedTurn, Never>?, turnInstruction: String?,
                                  inCrisis: Bool) async -> (prep: TurnPrep?, how: String, preparedFrom: String?, chosen: [RecallIndex.Hit]?) {
        guard let preparing else {
            guard !inCrisis, turnInstruction != nil, let lineID = lastTurnLineID, lineID == turnPrepLineID else { return (nil, "", nil, nil) }
            return (turnPrep, "(Prepared for this message before; reused for the reply asked for again.)", turnPrepPreparedFrom, turnPrepChosen)
        }
        let carried = turnPrep
        let carriedFrom = turnPrepPreparedFrom
        let waitStarted = ContinuousClock.now
        let arrived = await withTaskGroup(of: PreparedTurn?.self) { group in
            group.addTask { await preparing.value }
            group.addTask {
                try? await Task.sleep(for: carried == nil ? Self.firstTurnPrepDeadline : Self.turnPrepDeadline)
                return nil
            }
            let first = await group.next() ?? nil
            // Stops only the wait: a late answer still lands, for the next reply
            group.cancelAll()
            return first
        }
        let waited = ContinuousClock.now - waitStarted
        let seconds = String(format: "%.1f s", Double(waited.components.seconds) + Double(waited.components.attoseconds) / 1e18)
        if let arrived, let prep = arrived.prep {
            return (prep, "(Prepared for this message; the reply waited \(seconds) for it.)", arrived.preparedFrom, arrived.chosen)
        }
        let reason = arrived != nil ? "couldn't be prepared" : "weren't ready after \(seconds)"
        return (carried, "(This message's notes \(reason); these are from the turn before.)", carriedFrom, nil)
    }

    /// "What was sent" as the request goes out: their reactions and message, how much of the
    /// conversation went with it, the time, and memory.
    private func sentRecord(lastUser: String, momentNote: String,
                            guidanceSent: String?, guidancePreparedFrom: String?) -> SentInfo {
        var sent = SentInfo(sentTo: APIKeys.provider(store.settings).name)
        if !lastReactionNotes.isEmpty { sent.parts.append(.init(title: "Your reactions", text: lastReactionNotes.joined(separator: "\n"))) }
        if !lastUser.isEmpty { sent.parts.append(.init(title: "Your message", text: lastUser)) }
        let earlier = max(0, messages.filter { message in message["role"]?.string != "system" }.count - 1)
        if earlier > 0 { sent.parts.append(.init(title: "Earlier in this chat", text: "\(earlier) earlier message\(earlier == 1 ? "" : "s") in this conversation: what you said and Smith's replies.")) }
        sent.parts.append(.init(title: "The time, and how \(CompanionName.resolved(store.settings.name)) feels", text: momentNote))
        if let guidanceSent { sent.parts.append(.init(title: "Guidance for this reply", text: guidanceSent)) }
        if let guidancePreparedFrom { sent.parts.append(.init(title: "What the guidance was prepared from", text: guidancePreparedFrom)) }
        return sent
    }

    /// "What was sent", completed once the reply is in: the lookups, what never goes, and where
    /// the time went.
    private func completeSentRecord(_ sent: inout SentInfo, state: ReplyState, result: ChatTurnResult, speakAloud: Bool) {
        sent.parts += state.lookups.map { lookup in .init(title: Self.lookupTitle(lookup.0), text: lookup.1) }
        sent.parts.append(.init(title: "Never sent", text: "Money amounts, wellness notes, journal entries beyond what was recalled for this message (shown in the guidance), and anything you keep from AI in Chronicles. Smith's own instructions go along too; they hold nothing about you."))
        // Where the time went, before the first word
        var timing = result.timing.summary
        if let shown = state.firstShown {
            timing += "\nFirst words " + (speakAloud ? "spoken" : "on screen") + ": \(Int(shown.timeIntervalSince(state.began) * 1000)) ms"
        }
        timing += Self.timeline(state, spoken: speakAloud)
        sent.parts.append(.init(title: "Timing", text: timing))
    }

    /// Puts one sentence of the reply on the screen and, when spoken, in his voice: shown like
    /// subtitles, as its audio starts (at once when muted or if speech can't play).
    /// `nonverbal` shapes both his voice and his face for the reply's cues.
    private func presenter(reply: ReplyLine, state: ReplyState, speakAloud: Bool, nonverbal: NonverbalVoice) -> (String) -> Void {
        let turnID = turns.last?.lineID
        let voice = self.voice
        return { [weak self] sentence in
            guard self != nil else { return }
            let show = { [weak self] in
                guard let self, self.turns.last?.lineID == turnID, !state.withheld else { return }
                if state.firstShown == nil { state.firstShown = Date(); state.firstAudio = ContinuousClock.now }
                if let replyID = reply.id, let lineIndex = self.lines.firstIndex(where: { line in line.id == replyID }) { self.lines[lineIndex].text += " " + sentence }
                else {
                    // Faces made before the first words open the reply
                    let opening = self.facesBeforeReply.isEmpty ? "" : self.facesBeforeReply.joined(separator: " ") + " "
                    self.facesBeforeReply = []
                    let line = ChatLine(who: .smith, text: opening + sentence); reply.id = line.id; self.lines.append(line)
                    self.currentReplyID = line.id
                    // A face chosen before the reply appeared shows now, beside it
                    if self.expressionWaits, let chosen = self.expression { self.expression = (chosen.kind, Date()); self.expressionWaits = false }
                }
                // A cue he wrote ("*smiles*", "*nods*"), as this voice and moment express it, or a plain
                // yes or no to start, shows on his face as it is said
                if let cueExpression = OrbExpression.forPresented(sentence, voice: nonverbal) { self.express(cueExpression) }
                if let replyID = reply.id, let lineIndex = self.lines.firstIndex(where: { line in line.id == replyID }) {
                    self.headline = self.lines[lineIndex].text
                    if let sent = reply.sent { self.lines[lineIndex].sent = sent }
                }
            }
            if state.speechRequested == nil { state.speechRequested = ContinuousClock.now }
            if speakAloud { voice.speak(sentence, nonverbal: nonverbal, onStart: show) } else { show() }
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
        // The quiet note once a conversation: again only when the risk is more serious
        if risk.rating < .elevated, lines.contains(where: { line in line.who == .resources }) { return }
        lines.append(ChatLine(who: .resources, text: "", kind: risk.kind, urgent: risk.rating == .urgent))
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
    /// A conversation is summed up once it has been quiet this long (and again as it goes on), so
    /// a later one the same day has it to carry on from.
    static let sumUpAfterIdle: TimeInterval = 120

    private func scheduleCheckpoint() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: Self.sumUpAfterIdle, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isThinking, self.messages.contains(where: { message in message["role"]?.string == "assistant" }) else { return }
                // The transcript so far goes to Saved Chats too, so nothing said is ever left unsaved
                await self.saveChatSoFar()
                await self.wrapUp(self.messages)
            }
        }
    }

    /// This conversation's saved summary, updated rather than added again at each pause.
    @ObservationIgnored var summaryID: UUID?
    /// A dream under way (`dream`), and the same for the screen (Dream now shows it working).
    @ObservationIgnored var maintaining = false
    var dreaming = false
    /// The memory summary being written again (`refreshMemorySummary`).
    @ObservationIgnored var summaryRefreshing = false
    /// Why the last update of the memory summary left parts unwritten (shown on the memory page); nil when it didn't.
    var summaryProblem: String?

    /// "That's all" or End the conversation. Its transcript goes to Saved Chats, and it is summed up.
    func endConversation() async {
        // A reply still on its way is stopped first: left running, it would finish by
        // putting the whole transcript back behind the empty chat
        quiet()
        let transcript = messages
        let began = conversationBegan
        let notes = conversationNotes
        // What was said, word for word, for Saved Chats: every chat, every time
        let ending = endingChat()
        clearChat()
        let checkpoint = summaryID
        summaryID = nil
        forgetConversationUnderWay()
        // The chat closes: its transcript is saved to Saved Chats, then it is summed up
        await saveEndingChat(ending)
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

