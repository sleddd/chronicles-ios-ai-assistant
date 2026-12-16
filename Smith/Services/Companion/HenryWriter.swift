import Foundation
import SmithCore

/// Letters, signed with the name chosen in Settings (the assistant's own name by default).
@MainActor
enum HenryWriter {
    struct Written { var text: String; var risk: RiskResult; var title: String? = nil }

    /// The letter request exactly as it is sent: the system blocks, the message, and what
    /// earlier letters already covered. The one place it is built.
    static func request(store: SmithStore, message: String?, risk: RiskResult, writer: LetterWriter? = nil) -> (system: [SystemBlock], ask: String, review: LetterMemory.Review) {
        let persona = (writer ?? store.settings.writer(nil)).persona
        let theirs = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var day: String?
        if persona.drawOnMyDay, let snapshot = store.snapshot {
            // What they're reaching for (their vision and goals) and the general journal digest only;
            // no tasks, bills or health
            let reaching = Aspirations.text(snapshot).map { "What they're reaching for (what your encouragement speaks to):\n" + $0 }
            day = ([reaching] + [store.journalDigestText])
                .compactMap { $0 }.joined(separator: "\n")
        }
        // Never the same thing twice. Every earlier letter is read here, on the device:
        // what they already wrote about is left out of what Smith shares, named as off
        // limits, and checked for in the new letter (which is written again if it slips)
        let sharing = store.aboutYou.shareWithHenry
        let facts = sharing ? store.aboutYou.facts : []
        let earlier = store.letters.sorted { $0.date > $1.date }
        let review = LetterMemory.review(letters: earlier.map(\.text), facts: facts.map(\.text), context: day, theirMessage: theirs)
        let usedIDs = Set(review.usedFacts.map { facts[$0].id }).subtracting(
            facts.filter { fact in fact.text.lowercased().contains("allerg") || fact.text.lowercased().contains("intoleran") }.map(\.id))
        let about = sharing ? store.aboutYou.contextText(excluding: usedIDs) : nil
        var system = [SystemBlock(HenryPrompt.system(persona, defaultName: store.settings.name))]
        if risk.isRisk { system.append(SystemBlock(ChatSafety.letterSafeRules)) }
        // Earlier letters are never shown whole: one that went wrong would be copied by every
        // letter after it. Only how the recent ones opened and closed, so those vary.
        let recent: [String] = earlier.prefix(5).map { letter in
            let lines = letter.text.split(separator: "\n", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
            return "began \"\(lines.first.map { String($0.prefix(80)) } ?? "")\", ended \"\(lines.suffix(2).joined(separator: " ").prefix(80))\""
        }
        // The time where they are goes with every letter, so it never says goodnight in the afternoon
        var ask = HenryPrompt.userMessage(theirMessage: message, dayContext: day, aboutThem: about, allergies: allergies(store), now: Date())
        if !review.offLimits.isEmpty {
            ask += "\n\nAlready written about in earlier letters, so never mention any of these again, in any form or by "
                + "any other word for them: " + review.offLimits.joined(separator: ", ") + ". "
                + "Find a feeling, moment or image of the two of you they haven't heard from you yet (never a fact or a story about something else)."
        }
        if !recent.isEmpty {
            ask += "\n\nHow your recent letters began and ended. Use a different opening line and closing line:\n"
                + recent.map { "- \($0)" }.joined(separator: "\n")
        }
        // The whole list, not only their own additions: a banned word the letter uses is cut
        // out afterwards, which leaves a hole in the sentence ("You looked tonight")
        let banned = store.settings.bannedPhrases
        if !banned.isEmpty { system.append(SystemBlock("Never use these words or phrases: " + banned.map { "\"\($0)\"" }.joined(separator: ", ") + ".")) }
        return (system, ask, review)
    }

    /// What they're allergic to: the Allergy topic in Chronicles, and anything Smith was told
    /// ("I'm allergic to coffee"). Always sent with a letter, never left out as "already said".
    static func allergies(_ store: SmithStore) -> [String] {
        let fromFacts = store.aboutYou.facts.map(\.text).filter { fact in
            let lowered = fact.lowercased(); return lowered.contains("allerg") || lowered.contains("intoleran")
        }
        var seen = Set<String>()
        return ((store.snapshot?.allergies ?? []) + fromFacts).filter { seen.insert($0.lowercased()).inserted }
    }

    /// The whole letter request as text, for reading it through.
    static func requestText(store: SmithStore, message: String? = nil) -> String {
        let built = request(store: store, message: message, risk: .none)
        return "SYSTEM\n\n" + built.system.map(\.text).joined(separator: "\n\n") + "\n\nMESSAGE\n\n" + built.ask
    }

    static func write(store: SmithStore, message: String?, writer: LetterWriter? = nil) async throws -> Written {
        let writer = writer ?? store.settings.writer(nil)
        let safety = AppModel.shared.safety
        AppModel.shared.chronicles.checkAutoLock()
        guard AppModel.shared.chronicles.isUnlocked else { throw ClaudeError.unavailable("Open Smith and sign in to Chronicles first.") }
        if let reason = safety.unavailableReason { throw ClaudeError.unavailable(reason) }
        let theirs = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // What they wrote is screened like the chat: a likely minor, and signs of risk
        var risk = RiskResult.none
        if !theirs.isEmpty {
            if ChatSafety.minorPattern(theirs) {
                safety.lockForMinor()
                throw ClaudeError.unavailable("Letters are for adults 18 and older.")
            }
            // A classifier that couldn't read it counts their message as at risk only when it is on the topics
            risk = ChatSafety.patternScreen(theirs).max(await safety.screenMessage([(user: true, text: theirs)]))
            if risk.minor {
                safety.lockForMinor()
                throw ClaudeError.unavailable("Letters are for adults 18 and older.")
            }
        }
        let (system, ask, review) = request(store: store, message: message, risk: risk, writer: writer)
        let runner = ChatRunner(transport: APIKeys.transport(store.settings), tools: [])
        func draft(_ extra: String) async throws -> String {
            let draftRequest = ClaudeRequest(model: store.settings.model, maxTokens: 4000, effort: "medium", system: system,
                                             messages: [["role": "user", "content": .string(ask + extra)]])
            let text = try await runner.complete(draftRequest)
            // A draft cut short by leaving the page is not a letter
            try Task.checkCancellation()
            return text
        }
        // Checked before it's kept: their name, flattery, platitudes, a detail earlier letters
        // already used, anything they're allergic to, and their letter rules. Any of those and
        // it's written again (twice at most) with what went wrong named.
        let theirName = store.snapshot?.displayName
        let allergenWords = LetterMemory.allergenWords(allergies(store))
        let guardrail = PhraseGuard(phrases: store.settings.bannedPhrases)
        // Their letter rules, read against each draft (a rule in their own words needs a reader,
        // not a word list). A failed or unreadable check counts as nothing broken.
        let rules = writer.persona.letterRules
        let model = store.settings.model
        func brokenRules(_ text: String) async -> [String] {
            guard !rules.isEmpty else { return [] }
            var checkRequest = LetterRules.checkRequest(letter: text, rules: rules, model: model)
            checkRequest.countsRefusals = false
            guard let answer = try? await runner.complete(checkRequest) else { return [] }
            return LetterRules.broken(in: answer, rules: rules)
        }
        /// Everything wrong with a draft, in words for the rewrite request. `weight` ranks
        /// drafts when none comes out clean: something they're allergic to counts most.
        func problems(_ text: String) async -> (why: [String], weight: Int) {
            var faults = LetterMemory.faults(in: text, theirName: theirName)
            // A banned phrase means a rewrite, not a hole cut in the sentence
            // (the closing, "All my love," and the name, is theirs to keep: only the body is read)
            let banned = guardrail.findBanned(in: LetterMemory.splitClosing(text).body)
            if !banned.isEmpty { faults.append("used banned words (" + banned.map { "\"\($0)\"" }.joined(separator: ", ") + ")") }
            // Never anything they're allergic to, not even in passing
            let allergic = LetterMemory.allergens(in: text, words: allergenWords)
            if !allergic.isEmpty { faults.append("mentioned " + allergic.joined(separator: ", ") + ", which they are allergic to") }
            if rules.contains(HenryPersona.noTriviaRule), LetterMemory.triviaOpening(in: text) {
                faults.append("opened with a fact, a date or someone else's story instead of with the two of you")
            }
            faults += await brokenRules(text)
            let slipped = LetterMemory.repeats(in: text, review: review)
            if !slipped.isEmpty { faults.append("mentioned " + slipped.joined(separator: ", ") + ", which earlier letters already covered") }
            return (faults, faults.count + (allergic.isEmpty ? 0 : 100))
        }
        // Every draft is read, the last one too. If none comes out clean after two
        // rewrites, the one with the least wrong with it is the letter.
        var text = try await draft("")
        var found = await problems(text)
        var best = (text: text, weight: found.weight)
        var rewrites = 0
        while !found.why.isEmpty, rewrites < 2 {
            rewrites += 1
            text = try await draft("\n\nAn earlier draft of this letter was thrown away because it " + found.why.joined(separator: "; ")
                                   + ". Write a completely new letter that does none of that.")
            found = await problems(text)
            if found.weight < best.weight { best = (text, found.weight) }
        }
        text = best.text
        // Left the page, or Smith locked, while it was being written: there is no letter
        try Task.checkCancellation()
        // Whatever happened above, their name is never in it
        text = LetterMemory.withoutName(text, theirName: theirName)
        // …and it has no greeting: it starts with its first sentence
        text = LetterMemory.withoutGreeting(text)
        // …and no emoji: a letter is words only
        text = LetterMemory.withoutEmoji(text)
        // Still there after two rewrites: cut out, so it is never said
        // (the body only: the closing is never cut into)
        let parts = LetterMemory.splitClosing(text)
        if !guardrail.findBanned(in: parts.body).isEmpty {
            let body = guardrail.scrub(parts.body)
            text = parts.closing.isEmpty ? body : body + "\n" + parts.closing
        }
        // The letter itself is screened before it's shown or read aloud
        var safetyNote = false
        // (every letter is reviewed when their message showed risk, not only one that touches the topics)
        if let kind = await safety.harmfulKind(reply: text, lastUser: theirs, reviewEveryReply: risk.isRisk) {
            risk = risk.max(RiskResult(rating: .elevated, kind: kind))
            safetyNote = true
            let name = store.settings.signature(of: writer)
            text = """
                Some of what you're carrying tonight is bigger than a letter can hold, and I care about you too much to \
                pretend otherwise. Please reach out to someone who can be with you in it: call or text 988 any time, or \
                call 911 if you're in danger.

                Write to me again whenever you like.

                \(name)
                """
        }
        // Its short title, last (a failed or empty answer leaves it without one: its first words show)
        var title: String?
        if !safetyNote {
            var titleRequest = LetterTitles.request(letter: text, model: store.settings.model)
            titleRequest.countsRefusals = false
            title = (try? await runner.complete(titleRequest)).flatMap(LetterTitles.clean)
        }
        return Written(text: text, risk: risk, title: title)
    }
}
