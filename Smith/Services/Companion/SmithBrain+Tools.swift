import Foundation
import SmithCore

// The tools Smith is given for a reply, and the runner that offers them.
extension SmithBrain {
    /// All of Smith's tools, and web search. `false` gives him none at all.
    static let toolsOn = true

    /// Every tool, each once: what hands over information (the time, the weather, the news, what
    /// was saved, their journal and media, their day, tasks, week, goals, bills and medications),
    /// the briefing, the day list, reminders, and, while Chronicles is unlocked and `actions`
    /// allows, acting in Chronicles (`scheduleTools`, then `chroniclesTools`).
    /// `smithContext`: the context already made for this reply (made here when there is none).
    /// One action context serves every Chronicles tool of the reply.
    func tools(_ smithContext: SmithContext? = nil, actions: Bool = true) -> [LocalTool] {
        guard Self.toolsOn else { return [] }
        let smithContext = smithContext ?? context()
        let digest = smithContext.journalDigest
        let weather = self.weather
        let store = self.store
        // Read when a tool runs, not when the reply began: a tool that reads after another
        // one wrote (two in the same reply) sees what was written
        let live = store.liveSnapshot
        let currentSnapshot: @Sendable () -> ChroniclesSnapshot? = { live.get() }
        let fresh: @Sendable () -> SmithContext = { var refreshed = smithContext; refreshed.snapshot = live.get(); return refreshed }
        // Each read of Chronicles syncs first, and says when its data is from
        let synced: @Sendable () async -> String = { [weak self] in await self?.freshenChronicles() ?? "" }
        let reads: [LocalTool] = [
            TodayOverviewTool(context: fresh), FindTasksTool(snapshot: currentSnapshot), PlanReviewTool(snapshot: currentSnapshot, today: { smithContext.today }),
            GoalsProgressTool(snapshot: currentSnapshot), BillsDueTool(context: fresh),
            MedicationsTool(snapshot: currentSnapshot, today: { smithContext.today }), FindMediaTool(snapshot: currentSnapshot),
            PrioritiesTool(snapshot: currentSnapshot), WinsTool(snapshot: currentSnapshot),
        ]
        let actionContext = actions && chronicles.isUnlocked ? turnActionContext() : nil
        let chat: [LocalTool] = reads.map { readTool in FreshRead(readTool, before: synced) } + [
            CurrentTimeTool(),
            WeatherTool { try await weather.fetchLine() },
            NewsTool(),
            MemoryTool { [weak self] action in
                // A search matches by meaning with Apple's sentence model: off the main thread
                if case .search(let query) = action, let memories = await MainActor.run(body: { self?.searchableMemories() }) {
                    let found = await Task.detached(priority: .userInitiated) {
                        MemoryRecall.text(store: memories.aboutYou, conversations: memories.conversations, query)
                    }.value
                    // And their Chronicles entries that relate to it by meaning (what the guidance step used to recall)
                    // …and, when goals are paused, that memories about them may be out of date
                    let pausedNote = await MainActor.run { GoalStanding.memoryNote(self?.store.snapshot) }
                    return found + (await self?.relatedEntries(query.text) ?? "") + pausedNote
                }
                return await MainActor.run { self?.memory(action) ?? "Not saved." }
            },
            // Their journal itself (every entry not hidden from AI in Chronicles), searched on the device
            SearchJournalTool { [weak self] query in await self?.chronicles.searchJournal(query) },
            FindTagsTool { await MainActor.run { store.taggedEntries } },
            ReactTool { [weak self] emoji in await MainActor.run { self?.react(emoji) ?? false } },
            ExpressTool { [weak self] orbExpression in await MainActor.run { self?.express(orbExpression, waitForReply: true, inReply: true) } },
            // Memory on the hot path: the skills say when, and catch_up is where things stand
            LoadSkillTool(companionName: CompanionName.resolved(store.settings.name), personName: SmithContext.userName(store.snapshot)),
            CatchUpTool { [weak self] in await MainActor.run { self?.catchUp() ?? "Nothing to catch up on." } },
        ] + (actionContext.map(scheduleTools) ?? [])
        let assistant: [LocalTool] = [
            JournalSummaryTool { digest },
            // The briefing is a tool like the rest: its material is fetched when one is asked for
            MorningBriefingTool { [weak self] in
                guard let self else { return "Nothing to brief." }
                await self.weather.refresh(fahrenheit: self.store.settings.fahrenheit)
                let line = await MainActor.run { self.weather.report?.line }
                var dayContext = fresh(); dayContext.weatherLine = line
                return dayContext.dayText(full: true)
            },
            ShowDayListTool { [weak self] in await MainActor.run { self?.showDayList() ?? [] } },
            RemindersTool(list: { await MainActor.run { store.reminders } },
                          save: { [weak self] reminder in await MainActor.run { store.saveReminder(reminder); self?.noteWrite() } },
                          remove: { [weak self] reminderID in await MainActor.run { store.deleteReminder(reminderID); self?.noteWrite() } },
                          today: { smithContext.today }),
        ] + (actionContext.map(chroniclesTools) ?? [])
        // The rest (the journal summary, the briefing, the day list, reminders, doses, habits,
        // bills, tags, entries…): each once, the ones above first
        var seen = Set(chat.map(\.name))
        return chat + assistant.filter { tool in seen.insert(tool.name).inserted }
    }

    /// The one action context for this reply's Chronicles tools: a write also marks the
    /// exchange under way as one that changed something.
    private func turnActionContext() -> ChroniclesActionContext {
        var actionContext = chronicles.actionContext(estimate: nutrientEstimator())
        let didWrite = actionContext.didWrite
        actionContext.didWrite = { [weak self] result in
            await MainActor.run { self?.noteWrite() }
            await didWrite(result)
        }
        return actionContext
    }

    /// Acting in Chronicles. Their schedule (tasks, events, blockers, the priorities list, a plan
    /// of several changes at once, and Undo) and their recipes and shopping list change something
    /// only when `explicit` is true (they asked, or said yes). Meal, Media, wellness and journal writes
    /// have Undo. Media writes and the wellness eating rating require a direct request. Saved conversations
    /// and messages are copied word for word by the app.
    /// (Doses, habits, tags, bills and the rest come from `chroniclesTools`, added in `tools`.)
    private func scheduleTools(_ actionContext: ChroniclesActionContext) -> [LocalTool] {
        let userMessage = latestMessageText
        return [AddTaskTool(actionContext), SetTaskStatusTool(actionContext), EditTaskTool(actionContext), TaskBlockersTool(actionContext), DeleteTaskTool(actionContext),
                EditPrioritiesTool(actionContext), EditEventTool(actionContext), ApplyPlanTool(actionContext), UndoChangeTool(actionContext),
                LogMealTool(actionContext, userMessage: userMessage, earlierMessages: earlierMessageTexts),
                AddWinTool { [weak self] text, newList in await self?.addWinFromChat(text, newList: newList) ?? "The win couldn't be added just now." },
                UpdateWellnessTool(actionContext, userMessage: userMessage),
                AddMediaTool(actionContext, userMessage: userMessage), UpdateMediaTool(actionContext, userMessage: userMessage), SaveNoteTool(actionContext),
                AddRecipeTool(actionContext), UpdateRecipeTool(actionContext), AddToShoppingListTool(actionContext),
                // Word for word, copied by the app (never retyped by the model): this conversation, or
                // something they sent in it, such as a pasted chat
                SaveConversationTool(actionContext) { [weak self] in await self?.transcriptLines() ?? [] },
                SaveMessageTool(actionContext) { [weak self] in await self?.theirMessages() ?? [] }]
    }

    /// Every other Chronicles action (doses, habits, tags, bills, entries…).
    private func chroniclesTools(_ actionContext: ChroniclesActionContext) -> [LocalTool] {
        let saveChat = SaveConversationTool(actionContext) { [weak self] in await self?.transcriptLines() ?? [] }
        return ChroniclesActionTools.all(actionContext, userMessage: latestMessageText) + [saveChat]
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
        await MainActor.run { lines.filter { line in line.who == .you }.map(\.text) }
    }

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
    func runner(_ smithContext: SmithContext, exposure: ToolExposure? = nil) -> ChatRunner {
        let all = tools(smithContext)
        let catalog = Dictionary(all.map { tool in (tool.name, tool.description) }, uniquingKeysWith: { first, _ in first })
        let discovery: [LocalTool] = exposure.map { toolExposure in [DiscoverToolsTool(exposure: toolExposure, catalog: catalog)] } ?? []
        var chatRunner = ChatRunner(transport: APIKeys.transport(store.settings), tools: all + discovery,
                                    phraseGuard: PhraseGuard(phrases: store.settings.bannedPhrases))
        chatRunner.exposure = exposure
        return chatRunner
    }
}
