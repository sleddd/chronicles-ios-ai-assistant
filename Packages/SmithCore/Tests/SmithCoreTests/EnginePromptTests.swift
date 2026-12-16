import Foundation
import Testing
@testable import SmithCore

// The texts the engine produces: disposition lines (Oread test/lore.test.js), feeling with reasons
// and the time line (Oread test/turnPipeline.test.js), the turn note and the stable prefix.

@Suite struct EnginePromptTests {
    let lore = PersonalityLore.standard
    let engine = CompanionEngine(companionName: "Sam")

    func axisText(_ axis: PersonalityAxis, _ band: TraitBand) -> String {
        lore.axisLore(axis)?.textByBand[band] ?? "missing"
    }

    func language(_ axis: PersonalityAxis, _ band: TraitBand) -> LanguageLines? {
        lore.axisLore(axis)?.languageByBand[band]
    }

    @Test func theDefaultPersonalityReadsAsTheMiddleBandWithSincerity() throws {
        let lines = DispositionText.lines(lore: lore, personality: .neutral, mood: .neutral, companionName: "Sam")
        let honesty = try #require(language(.honestyHumility, .veryHigh))
        #expect(lines == [
            axisText(.valence, .mid), axisText(.reactivity, .mid), axisText(.conscientiousness, .mid),
            axisText(.openness, .mid), axisText(.agency, .mid), axisText(.communion, .mid),
            axisText(.honestyHumility, .veryHigh), honesty.description, honesty.reaction,
            axisText(.attachmentAnxiety, .mid), axisText(.attachmentAvoidance, .mid),
            "Right now you feel neutral. This is how you really feel in this moment.",
            lore.moodRule,
            "Stay Sam consistently across the conversation. Let these traits show through how you speak, not by naming or describing them.",
        ])
        #expect(lines[6] == "You are scrupulously sincere and unassuming. You never flatter or inflate yourself, and you tell people the truth even when they won’t like it.")
    }

    @Test func eachTraitTextIsFollowedByItsLanguageLines() throws {
        let lines = DispositionText.lines(lore: lore, personality: CompanionPersonality.neutral.setting(.agency, to: 1),
                                          mood: .neutral, companionName: "Sam")
        let traitIndex = try #require(lines.firstIndex(of: axisText(.agency, .high)))
        let agencyLanguage = try #require(language(.agency, .high))
        #expect(lines[traitIndex + 1] == agencyLanguage.description)
        #expect(lines[traitIndex + 2] == agencyLanguage.reaction)
    }

    @Test func patternsTagsAndSituationalRulesFollowTheTraitsInLorebookOrder() {
        let personality = CompanionPersonality(
            traitValues: [.agency: 1, .communion: 1],
            voiceTags: ["candor", "dry"],
            situationalRules: [SituationalRule(situation: "upset", axis: .communion, direction: .high, amount: .slight),
                               SituationalRule(situation: "unknown", axis: .agency, direction: .low, amount: .strong)]
        )
        let lines = DispositionText.lines(lore: lore, personality: personality, mood: .neutral, companionName: "Sam")
        let leader = "Together, your confidence and warmth let you say plainly what you think without pressing it on anyone."
        let dry = "Your humor is dry and understated. You let a well-placed observation do the work."
        let candor = "When honesty and comfort conflict, you choose honesty, delivered with care."
        let situational = "When the person is upset, you become somewhat more warm."
        let positions = [leader, dry, candor, situational].compactMap { lines.firstIndex(of: $0) }
        #expect(positions.count == 4)
        #expect(positions == positions.sorted())
        #expect(lines.filter { $0.hasPrefix("When ") && $0.contains("you become") }.count == 1, "unknown situations are skipped")
    }

    @Test func moodDialsPastTheThresholdPullTheirLines() throws {
        let mood = Mood(pleasure: 1.4, arousal: -1.2, dominance: 0)
        let lines = DispositionText.lines(lore: lore, personality: .neutral, mood: mood, companionName: "Sam")
        let pleasureLines = try #require(lore.moodAxisLines[.pleasure])
        let arousalLines = try #require(lore.moodAxisLines[.arousal])
        let dominanceLines = try #require(lore.moodAxisLines[.dominance])
        #expect(lines.contains(pleasureLines.high) && lines.contains(arousalLines.low))
        #expect(!lines.contains(dominanceLines.high) && !lines.contains(dominanceLines.low))
        #expect(lines.contains("Right now you feel relaxed. This is how you really feel in this moment."))
        #expect(lines[lines.count - 2] == lore.moodRule)
    }

    @Test func feelingComesWithItsReasonsNotInstructions() {
        let struck = Appraisal(goalImpact: -0.7, control: -0.3, threat: 0.7, safety: 0, socialMeaning: .hostility)
        var praise = struck
        praise.goalImpact = 0.9
        praise.socialMeaning = .praise
        let state = CompanionEngineState(
            mood: .neutral, stress: 1.2, hurt: LingeringHurt(sinceEvent: 2, socialMeaning: .hostility),
            ledger: [LedgerEntry(eventNumber: 4, date: engineTestDate, from: .personMessage, appraisal: struck),
                     LedgerEntry(eventNumber: 5, date: engineTestDate, from: .ownReply, appraisal: praise)],
            eventCount: 5, regard: 2
        )
        #expect(FeelingReasons.lines(companionName: "Sam", personName: "Robin", state: state) == [
            "Where Sam's feeling comes from:",
            "- What Robin just said reached Sam as an attack: it hurt, it felt like a threat and it was out of their hands.",
            "- This did not start just now. Sam has been carrying a hurt since earlier, from an attack, and nothing since has settled it.",
            "- Sam has been under strain for a while and is nearer their edge than usual.",
            "- Underneath whatever this moment brings, Sam is fond of Robin. That is a lasting feeling. "
                + "A mood doesn't undo it, and it doesn't undo the mood: both are true at once.",
        ])

        let fresh = engine.initialState(for: .neutral)
        #expect(FeelingReasons.lines(companionName: "Sam", personName: nil, state: fresh) == [
            "Where Sam's feeling comes from:",
            "- Underneath whatever this moment brings, Sam is fond of the person. That is a lasting feeling. "
                + "A mood doesn't undo it, and it doesn't undo the mood: both are true at once.",
        ])
        var indifferent = fresh
        indifferent.regard = 0
        #expect(FeelingReasons.lines(companionName: "Sam", personName: "Robin", state: indifferent).isEmpty)

        let kindness = Appraisal(goalImpact: 0.1, socialMeaning: .kindness)
        let newHurt = CompanionEngineState(
            mood: .neutral, hurt: LingeringHurt(sinceEvent: 1, socialMeaning: nil),
            ledger: [LedgerEntry(eventNumber: 1, date: engineTestDate, from: .personMessage, appraisal: kindness)],
            eventCount: 1, regard: 0
        )
        #expect(FeelingReasons.lines(companionName: "Sam", personName: "Robin", state: newHurt) == [
            "Where Sam's feeling comes from:",
            "- What Robin just said reached Sam as a kindness.",
        ], "a hurt that began this turn isn't carried yet")
    }

    @Test func theTimeLineGivesLocalTimeAndOnlyANoticeableGap() throws {
        let now = try #require(DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(identifier: "UTC"),
                                              year: 2026, month: 10, day: 31, hour: 21, minute: 40).date)
        let london = try #require(TimeZone(identifier: "Europe/London"))
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        let afterAbsence = TimeNote.text(now: now, timeZone: london, previousMessageAt: now.addingTimeInterval(-3 * 86_400),
                                         companionName: "Sam", personName: "Robin")
        #expect(afterAbsence == """
            Real-world time for Robin: Saturday, October 31, 2026 at 9:40 PM.
            It has been 3 days since the message before this one.
            This is background for Sam, like the light outside: it can colour the mood. Never remark on the gap, \
            on Robin having been away or coming back, or on how long they stayed. Never use it to suggest they \
            should sleep, eat or stop, and don't mention the time unless they do.
            """)
        let midConversation = TimeNote.text(now: now, timeZone: newYork, previousMessageAt: now.addingTimeInterval(-5 * 60),
                                            companionName: "Sam", personName: nil)
        #expect(midConversation.contains("Real-world time for the person: Saturday, October 31, 2026 at 5:40 PM."))
        #expect(!midConversation.contains("It has been"))
        let afterHours = TimeNote.text(now: now, timeZone: london, previousMessageAt: now.addingTimeInterval(-2 * 3_600 - 59),
                                       companionName: "Sam", personName: nil)
        #expect(afterHours.contains("It has been 2 hours since"))
        let firstMessage = TimeNote.text(now: now, timeZone: london, previousMessageAt: nil, companionName: "Sam", personName: nil)
        #expect(!firstMessage.contains("It has been"))
    }

    @Test func theTurnNoteCarriesTimeDispositionAndFeelingInOrder() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var state = engine.initialState(for: .neutral)
        state = engine.personMessage(text: "I'm so tired of this, the printer jammed again before my deadline.",
                                     reading: EmotionReading([.annoyance: 0.6, .disappointment: 0.3, .neutral: 0.2]),
                                     personality: .neutral, state: state, at: now).state
        let utc = try #require(TimeZone(identifier: "UTC"))
        let note = TurnNote.text(engine: engine, basePersonality: .neutral, state: state, personName: "Robin",
                                 now: now, timeZone: utc, previousMessageAt: now.addingTimeInterval(-4 * 3_600))
        let sections = note.components(separatedBy: "\n\n")
        #expect(sections.count == 3)
        #expect(sections[0] == EngineTexts.noteOpening)
        #expect(sections[1].hasPrefix("Real-world time for Robin: "))
        #expect(sections[1].contains("It has been 4 hours"))
        #expect(sections[2].hasPrefix("How Sam speaks and carries themselves:\n"))
        #expect(sections[2].contains("Where Sam's feeling comes from:"))
        // Their hard day, confided: it weighs on Sam, but it isn't a wound and doesn't linger
        #expect(sections[2].contains("- What Robin just said reached Sam as being confided in: it was hard to hear."))
        #expect(state.hurt == nil)
        #expect(!note.contains("{"))
    }

    @Test func theStablePrefixHoldsTheAdaptedConductRules() {
        let prefix = StablePrefix.text(companionName: "Sam", personName: "Robin")
        #expect(prefix.hasPrefix("How Sam talks:\n- Sam has a mind of their own"))
        #expect(prefix.contains("Sam is an AI and doesn't pretend otherwise: no invented days"))
        #expect(prefix.contains("they never change what Sam judges to be true or right"))
        #expect(prefix.contains("- Sam always reacts to what just happened, in their own way"))
        #expect(prefix.contains("no telling them to eat, sleep, rest"))
        #expect(prefix.contains("Never reassure them that Sam is here"))
        #expect(prefix.contains("Never send Robin away or wind the evening down"))
        #expect(prefix.contains("never several in a row"))
        #expect(prefix.contains("explain your reasoning"))
        #expect(!prefix.contains("{") && !prefix.lowercased().contains("roleplay") && !prefix.contains("*"))
        #expect(StablePrefix.text(companionName: "Sam", personName: " ").contains("Never tell the person what to do"))
    }
}
