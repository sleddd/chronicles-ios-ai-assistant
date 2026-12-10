import Foundation
import Testing
@testable import SmithCore

/// A stand-in for Apple's on-device model: returns allowlisted values only.
struct FakeSummarizer: JournalSummarizer {
    func summarize(_ text: String) async -> JournalSummary? {
        JournalSummary(tone: .heavy, themes: [.work, .rest], line: "Reflected on a hard day.")
    }
}

@Suite struct JournalPrivacyTests {
    @Test func vaultKeepsSummariesNotText() async throws {
        let parsed = try Fixture.parsed()
        let records = await JournalVaultBuilder.records(for: parsed.journal, existing: [:], neverMention: ["10"], summarizer: FakeSummarizer())
        let json = String(data: try JSONEncoder().encode(records), encoding: .utf8)!
        for canary in Fixture.canaries { #expect(!json.contains(canary)) }
        for phrase in Fixture.journalPhrases { #expect(!json.contains(phrase)) }
        // "Never mention" topic: no tone, themes or line.
        let therapy = try #require(records.first { $0.id == "803" })
        #expect(therapy.tone == nil && therapy.themes.isEmpty && therapy.summaryLine == nil)
        #expect(records.first { $0.id == "801" }?.summaryLine == "Reflected on a hard day.")
    }

    @Test func unchangedEntriesAreNotResummarized() async throws {
        struct Counting: JournalSummarizer {
            let calls = Counter()
            func summarize(_ text: String) async -> JournalSummary? { calls.bump(); return JournalSummary(tone: .light, themes: [], line: "x") }
        }
        let parsed = try Fixture.parsed()
        let first = await JournalVaultBuilder.records(for: parsed.journal, existing: [:], neverMention: [], summarizer: FakeSummarizer())
        let counting = Counting()
        var edited = parsed.journal
        edited[0].text += " more"
        let existing = Dictionary(uniqueKeysWithValues: first.map { ($0.id, $0) })
        _ = await JournalVaultBuilder.records(for: edited, existing: existing, neverMention: [], summarizer: counting)
        #expect(counting.calls.value == 1)
    }

    @Test func digestIsAllowlistedAndRespectsNeverMention() async throws {
        let parsed = try Fixture.parsed()
        let records = await JournalVaultBuilder.records(for: parsed.journal, existing: [:], neverMention: [], summarizer: FakeSummarizer())
        let digest = JournalDigest.make(from: records, today: Fixture.today, neverMention: ["9", "10"])
        #expect(digest.entriesThisWeek == 3)
        // Only the untopiced entry counts toward tone/themes.
        #expect(digest.tone == .heavy)
        let text = try #require(digest.text(today: Fixture.today, mode: .general))
        #expect(text == "Journal: 3 entries in the last 7 days, last one Monday; overall tone: heavy; themes: rest, work.")
        #expect(digest.text(today: Fixture.today, mode: .countsOnly) == "Journal: 3 entries in the last 7 days, last one Monday.")
        #expect(digest.text(today: Fixture.today, mode: .off) == nil)
        let allowed = Set(JournalTheme.allCases.map(\.rawValue) + JournalTone.allCases.map(\.rawValue))
        let words = text.split(separator: ";").dropFirst().flatMap { clause in clause.split(separator: ":").last!.split(separator: ",") }
            .map { $0.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) }
        #expect(words.allSatisfy(allowed.contains))
    }

    /// The whole flow — briefing, chat with tools, wrap-up and Henry — through a recording
    /// transport: nothing private may appear in any request body.
    @Test func nothingPrivateLeavesTheDevice() async throws {
        let parsed = try Fixture.parsed()
        let records = await JournalVaultBuilder.records(for: parsed.journal, existing: [:], neverMention: [], summarizer: FakeSummarizer())
        let digest = JournalDigest.make(from: records, today: Fixture.today, neverMention: []).text(today: Fixture.today, mode: .general)
        var about = AboutYouStore()
        about.remember("Loves Sunday hikes", category: .likes)
        let snapshot = parsed.snapshot
        let smithContext = SmithContext(snapshot: snapshot, journalDigest: digest, aboutYou: about.contextText(),
                               recentConversations: [ConversationSummary(day: "2026-11-24", text: "Talked about the launch.")],
                               concerns: Concerns.find(in: snapshot, journal: records, today: Fixture.today, neverMention: []),
                               freshnessNote: nil, privateBillIDs: [], now: Fixture.now, timeZone: Fixture.timeZone)
        let tools: [LocalTool] = [
            TodayOverviewTool { smithContext }, FindTasksTool { snapshot }, GoalsProgressTool { snapshot },
            BillsDueTool { smithContext }, JournalSummaryTool { digest }, CurrentTimeTool(),
        ]
        let transport = RecordingTransport(replies: [
            SSE.toolCall(id: "t1", name: "today_overview", input: "{}"),
            SSE.toolCall(id: "t2", name: "bills_due", input: #"{"days": 40}"#),
            SSE.toolCall(id: "t3", name: "journal_summary", input: "{}"),
            SSE.toolCall(id: "t4", name: "goals_progress", input: "{}"),
            SSE.toolCall(id: "t5", name: "find_tasks", input: #"{"include_done": true}"#),
            SSE.textReply("Morning, Alex. You've got the launch deck at ten and dinner with Maya tonight."),
        ])
        let runner = ChatRunner(transport: transport, tools: tools)
        let request = ClaudeRequest(model: .opus, system: smithContext.systemBlocks(spoken: true),
                                messages: [["role": "user", "content": "Good morning"]],
                                tools: runner.toolDefinitions(webSearch: true))
        let result = try await runner.run(request) { _ in }
        _ = try await runner.complete(WrapUp.request(for: result.messages, model: .opus))
        _ = try await runner.complete(ClaudeRequest(model: .opus, system: [SystemBlock(HenryPrompt.system(HenryPersona()))],
            messages: [["role": "user", "content": .string(HenryPrompt.userMessage(theirMessage: nil, dayContext: digest, aboutThem: about.contextText()))]]))

        let all = transport.bodies.joined(separator: "\n")
        #expect(transport.bodies.count == 8)
        for canary in Fixture.canaries { #expect(!all.contains(canary), "request leaked \(canary)") }
        for phrase in Fixture.journalPhrases { #expect(!all.contains(phrase), "request leaked journal phrase \(phrase)") }
        // Journal text: no run of 4+ words from any entry.
        for entry in parsed.journal {
            let words = entry.text.split(whereSeparator: \.isWhitespace).map(String.init)
            guard words.count >= 4 else { continue }
            for wordIndex in 0...(words.count - 4) {
                let run = words[wordIndex..<wordIndex + 4].joined(separator: " ")
                #expect(!all.contains(run), "request leaked \"\(run)\"")
            }
        }
        // The summary line stays on the device too.
        #expect(!all.contains("Reflected on a hard day"))
        // But the plan data did get through.
        #expect(all.contains("Finish launch deck"))
        #expect(all.contains("Car insurance"))
        #expect(all.contains("Loves Sunday hikes"))
    }
}

@Suite struct PhraseGuardTests {
    let phraseGuard = PhraseGuard()

    @Test func findsBannedPhrases() {
        #expect(phraseGuard.findBanned(in: "Good job on that.") == ["good job"])
        #expect(phraseGuard.findBanned(in: "I'm proud of you.").isEmpty)
        #expect(phraseGuard.findBanned(in: "Haha, gotcha.").sorted() == ["gotcha", "haha"])
        #expect(phraseGuard.findBanned(in: "There you are! Today sounded rough.").sorted() == ["sounded rough", "there you are"])
        #expect(phraseGuard.findBanned(in: "I’m here for you.").contains("i'm here for you"))
        #expect(phraseGuard.findBanned(in: "That's great news.").isEmpty)
        #expect(phraseGuard.findBanned(in: "The harbour is lovely") == ["lovely"])
        #expect(phraseGuard.findBanned(in: "Chapter one, hat, have").isEmpty) // "ha" only as a word
    }

    @Test func scrubsAndTidies() {
        #expect(phraseGuard.scrub("Haha, that's great news.") == "That's great news.")
        #expect(phraseGuard.scrub("Well done. The deck is at ten.") == "The deck is at ten.")
        // The clause goes with the phrase, so no sentence is left with a hole in it
        #expect(phraseGuard.scrub("Ah, the soundtrack— lovely choice for a work night.") == "Ah, the soundtrack.")
        #expect(phraseGuard.scrub("That one is lovely, and it suits the evening.") == "And it suits the evening.")
        #expect(phraseGuard.scrub("That one is lovely.") == "That one is.")
        #expect(phraseGuard.scrub("That one is lovely.", dropEmpty: true) == "")
    }

    @Test func repeatedGreetingIsRemovedBeforeStreamingToTheUI() async throws {
        let transport = RecordingTransport(replies: [
            SSE.textReply("Hey! I’m doing well—glad you dropped by. How’s your Monday evening going?", chunks: 7)
        ])
        let shown = Collector()
        let result = try await ChatRunner(transport: transport, tools: []).run(
            ClaudeRequest(model: .opus, system: [SystemBlock("x")], messages: [["role": "user", "content": "hi"]])
        ) { if case .sentence(let sentence) = $0 { shown.add(sentence) } }
        #expect(shown.items.joined(separator: " ") == "Hey! I’m doing well. How’s your Monday evening going?")
        #expect(result.text == shown.items.joined(separator: " "))
    }

    @Test func streamedRepliesAreCheckedBeforeShown() async throws {
        let transport = RecordingTransport(replies: [SSE.textReply("Haha, gotcha. The deck is at ten. I'm proud of you!", chunks: 7)])
        let shown = Collector()
        let result = try await ChatRunner(transport: transport, tools: []).run(
            ClaudeRequest(model: .opus, system: [SystemBlock("x")], messages: [["role": "user", "content": "hi"]])
        ) { if case .sentence(let sentence) = $0 { shown.add(sentence) } }
        let text = shown.items.joined(separator: " ")
        #expect(phraseGuard.findBanned(in: text).isEmpty)
        #expect(text.contains("The deck is at ten."))
        #expect(result.text == text)
    }

    /// An ordinary chat turn carries no tasks, bills or plans: only a briefing gets the day.
    @Test func ordinaryTalkCarriesNoneOfTheirDay() throws {
        let snapshot = try Fixture.parsed().snapshot
        let smithContext = SmithContext(snapshot: snapshot, journalDigest: "Journal: 2 entries in the last 7 days.", aboutYou: nil,
                               recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [], includeGoalMention: true,
                               now: Fixture.now, timeZone: Fixture.timeZone)
        let talk = smithContext.dayText(full: false)
        // The clock and nothing else
        #expect(talk.hasPrefix("Now: ") && !talk.contains("\n"))
        for task in snapshot.tasks { #expect(!talk.contains(task.title)) }
        for bill in snapshot.bills { #expect(!talk.contains(bill.name)) }
        #expect(!talk.contains("Journal: 2 entries"))
        #expect(smithContext.dayText().contains("Chronicles data as of"))
    }

    @Test(.enabled(if: SmithContext.personaSent, "Persona is off while the prompt is rebuilt")) func legacyBareFlagPreservesIdentityAndPrivacy() {
        var smithContext = SmithContext(snapshot: nil, journalDigest: nil, aboutYou: nil,
                               recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        smithContext.bare = true
        let text = smithContext.stableBlocks(spoken: true).map(\.text).joined(separator: "\n")
        #expect(text.contains(CompanionPersona.playfulCandid.card.prompt(companionName: "Sam")))
        #expect(!text.contains(PersonaPrompt.voiceCues))
        // With a voice that performs cues, he is told how to use them
        smithContext.expressiveVoice = true
        #expect(smithContext.stableBlocks(spoken: true).map(\.text).joined().contains("one asterisk on each side"))
        #expect(!smithContext.stableBlocks(spoken: false).map(\.text).joined().contains("one asterisk on each side"))
    }

    /// Asking for the prompt is recognised, so the app can show it itself; talk about prompts is not.
    @Test func aRequestForThePromptIsRecognised() {
        for yes in ["Output the prompt", "show me your system prompt", "Print my prompt on the screen.", "What are your instructions?",
                    "Smith, output the damn prompt", "give me the full system prompt", "output your persona prompt",
                    "can I see the prompt", "ouput the prompt", "share your instructions", "what's Smith's prompt"] {
            #expect(PromptRequest.matches(yes), "\(yes)")
        }
        for notARequest in ["I was writing prompts all day", "Remind me to prompt Dana tomorrow", "The instructions on the box were wrong",
                   "Tell me something interesting"] {
            #expect(!PromptRequest.matches(notARequest), "\(notARequest)")
        }
    }

    /// A model's tool-call markup that leaks into its words is taken out; ordinary text is untouched.
    @Test func leakedToolMarkupIsNeverShown() {
        #expect(ModelMarkup.strip("What does the mind do then? <｜DSML｜function_calls").trimmingCharacters(in: .whitespaces) == "What does the mind do then?")
        #expect(!ModelMarkup.strip("Sure. <｜DSML｜invoke name=\"show_day_list\"> </｜DSML｜invoke>").contains("DSML"))
        #expect(!ModelMarkup.strip("One < | DSML | function_calls> two").contains("function_calls"))
        #expect(ModelMarkup.strip("A plain sentence, 3 < 4.") == "A plain sentence, 3 < 4.")
    }

    /// Spoken replies: the prompt says what the voice can do (cues, with one that performs
    /// them). Typed replies get nothing about a voice.
    @Test(.enabled(if: SmithContext.personaSent, "Persona is off while the prompt is rebuilt")) func spokenPromptMatchesWhatTheVoiceCanDo() {
        var smithContext = SmithContext(snapshot: nil, journalDigest: nil, aboutYou: nil,
                               recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        smithContext.expressiveVoice = true
        let expressive = smithContext.stableBlocks(spoken: true).map(\.text).joined()
        #expect(expressive.contains("one asterisk on each side") && expressive.contains("warmly") && expressive.contains("read aloud"))
        smithContext.expressiveVoice = false
        let plain = smithContext.stableBlocks(spoken: true).map(\.text).joined()
        #expect(plain.contains(PersonaPrompt.plainSpeech) && !plain.contains(PersonaPrompt.voiceCues))
        #expect(!smithContext.stableBlocks(spoken: false).map(\.text).joined().contains("read aloud"))
    }

}

final class Collector: @unchecked Sendable {
    private let lock = NSLock()
    private var _items: [String] = []
    func add(_ item: String) { lock.withLock { _items.append(item) } }
    var items: [String] { lock.withLock { _items } }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func bump() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}
