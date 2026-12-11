import Foundation
import SmithCore

// Siri: one question, one answer, outside the live conversation.
extension SmithBrain {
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
        // Memory can be searched and read, never written
        let lookups: [LocalTool] = tools(smithContext, actions: false).compactMap { tool in
            guard !hidden.contains(tool.name) else { return nil }
            if !tool.changesData { return tool }
            return tool is MemoryTool ? ReadOnlyTool(tool) : nil
        }
        let runner = ChatRunner(transport: APIKeys.transport(store.settings), tools: lookups,
                                phraseGuard: PhraseGuard(phrases: store.settings.bannedPhrases))
        // The same screening as the chat: the classifier reads the question while the answer
        // is made, the safe rules apply if the open chat is under them, and the answer is
        // screened whole before a word of it is spoken
        let screen = Task { await safety.screenMessage([(user: true, text: question)]) }
        let request = ClaudeRequest(model: store.settings.model, effort: "low",
                                    system: ChatSafety.withBaseline(SmithContext.withMoment(smithContext.stableBlocks(spoken: true),
                                                                                            moment: smithContext.momentNote(state: smithContext.engine.initialState(for: smithContext.personality),
                                                                                                                            previousMessageAt: nil)),
                                                                    inCrisis: safety.safeMode || ChatSafety.touchesRiskTopics(question)) + safety.extraRules,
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
}
