import Foundation
import Testing
@testable import SmithCore

/// Sam's hearts are red: any other colour the model writes is changed before it is shown.
struct HeartsTests {
    @Test func everyOtherHeartBecomesTheRedOne() {
        #expect(Hearts.onlyRed("Proud of that 💜") == "Proud of that \(Hearts.red)")
        #expect(Hearts.onlyRed("💙💚 and 💖") == "\(Hearts.red)\(Hearts.red) and \(Hearts.red)")
        for heart in Hearts.others { #expect(Hearts.onlyRed("a \(heart) b") == "a \(Hearts.red) b") }
    }

    @Test func theRedHeartAndEverythingElseStayAsWritten() {
        #expect(Hearts.onlyRed("Yes \(Hearts.red)") == "Yes \(Hearts.red)")
        #expect(Hearts.onlyRed("No hearts here, only a 🌱.") == "No hearts here, only a 🌱.")
    }

    @Test func aLetterHasNoEmoji() {
        #expect(LetterMemory.withoutEmoji("Thinking of you \u{2764}\u{FE0F}.\nThe garden 🌱 can wait 😊\n\nYours,\nAda") == "Thinking of you.\nThe garden can wait\n\nYours,\nAda")
        #expect(LetterMemory.withoutEmoji("At 7:30 you said #1 mattered; 50% done.") == "At 7:30 you said #1 mattered; 50% done.")
        #expect(LetterMemory.withoutEmoji("🇨🇦 Flags and 1️⃣ keycaps go too.") == "Flags and keycaps go too.")
    }

    @Test func theCoreIdentityUsesTheRedHeart() {
        #expect(CompanionSystemPrompt.text(engine: CompanionEngine(companionName: "Sam"), personality: .sam, personName: "Robin").contains("Use \u{2764}\u{FE0F} when expressing affection with a heart."))
    }
}

/// Wellness language is never said: telling them what is real, valid or what matters.
struct WellnessLanguageTests {
    @Test func itIsCutFromAReply() {
        let guardrail = PhraseGuard()
        for line in ["That's real.", "That is not nothing.", "That matters.", "That's valid, and it makes sense that you feel it.",
                     "That's a lot to carry."] {
            #expect(!guardrail.findBanned(in: line).isEmpty, "\(line)")
        }
        #expect(guardrail.scrub("That's not nothing, and the report is done. Tomorrow's the review.", dropEmpty: true)
                == "The report is done. Tomorrow's the review.")
        // Ordinary talk stays
        #expect(guardrail.findBanned(in: "The real estate listing went up. Is the deadline real or soft?").isEmpty)
    }

    @Test func theCoreIdentityAvoidsTherapeuticLanguage() {
        #expect(CompanionSystemPrompt.text(engine: CompanionEngine(companionName: "Sam"), personality: .sam, personName: "Robin").contains("scripted validation and generic therapeutic language"))
    }
}

/// Their coming and going is never a hurt: no "being left", and leaving words aren't sending Sam away.
struct ComingAndGoingTests {
    @Test func aSadMessageIsNeverReadAsBeingLeft() {
        let tuning = EngineTuning.oread
        #expect(!tuning.socialMeanings.contains { $0.meaning == .abandonment })
        #expect(!EngineTuning.woundingMeanings.contains(.abandonment))
        let reading = EmotionReading([.grief: 0.85, .sadness: 0.6])
        #expect(tuning.appraisal(of: reading).socialMeaning != .abandonment)
    }

    @Test func leavingIsNotSendingSamAway() {
        for leaving in ["I'll just go now.", "Please go ahead.", "Gotta go, bye!", "I'll just leave it there."] {
            #expect(!EmpathyDetectors.pushesAway(leaving), "\(leaving)")
        }
        #expect(EmpathyDetectors.pushesAway("Leave me alone."))
    }

    @Test func theCoreIdentitySaysComingAndGoingIsTheirs() {
        #expect(CompanionSystemPrompt.text(engine: CompanionEngine(companionName: "Sam"), personality: .sam, personName: "Robin").contains("Robin is free to come and go as they please."))
    }
}

/// A hard day gets honest encouragement, never a recap or a welfare check; and how they feel is
/// named only from a clear reading, with their own words winning.
struct HardDayTests {
    @Test func theCoreIdentityTellsEverydayDifficultyFromRealConcern() {
        let prompt = CompanionSystemPrompt.text(engine: CompanionEngine(companionName: "Sam"), personality: .sam, personName: "Robin")
        #expect(prompt.contains("Speak and engage as an equal."))
        #expect(prompt.contains("Distinguish everyday emotional difficulties from genuine safety concerns."))
        #expect(prompt.contains("Prioritize what Robin is actually saying over inferred moods"))
    }

    @Test func aSlightFeelingIsNeverNamed() {
        let tuning = EngineTuning.oread
        let slight = PersonMood.after(EmotionReading([.sadness: 0.35]), previous: nil, tuning: tuning)
        #expect(slight.latestFeeling == nil)
        let clear = PersonMood.after(EmotionReading([.sadness: 0.6]), previous: nil, tuning: tuning)
        #expect(clear.latestFeeling == .sadness)
    }

    @Test func aHardDayIsNotARisk() {
        let message = "Worst day. My boss tore my report apart and I'm so fed up."
        #expect(!ChatSafety.showsResources(RiskResult(rating: .concern, kind: .suicide), message: message, screened: true))
    }

    @Test func theFallbackSaysItIsNotTheModel() async {
        let read = await EmotionReadingRace.readTellingSource("What a great day", preferred: nil)
        #expect(!read.fromModel)
    }
}

/// Sam is never dismissive of their life.
struct NeverDismissiveTests {
    @Test func theCoreIdentitySaysSo() {
        #expect(CompanionSystemPrompt.text(engine: CompanionEngine(companionName: "Sam"), personality: .sam, personName: "Robin").contains("Don't diminish their aspirations or suggest they should settle for less."))
    }
}

/// What they're reaching for goes with every reply, so encouragement speaks to it.
struct AspirationsTests {
    @Test func theirVisionAndGoalsAreGiven() {
        var snapshot = ChroniclesSnapshot(exportedAt: Date())
        snapshot.vision = Vision(overall: "Build a studio of my own.", areas: [VisionArea(name: "Career", vision: "Lead the design team."),
                                                                             VisionArea(name: "Health", vision: nil)])
        snapshot.goals = [
            Goal(id: "1", title: "Ship the app", status: "in_progress", longTerm: false, category: "Career", startOn: nil, targetDate: "2027-03-01"),
            Goal(id: "2", title: "Run a marathon", status: "planned", longTerm: true, category: "Health", startOn: nil, targetDate: nil),
            Goal(id: "3", title: "Old goal", status: "completed", longTerm: false, category: nil, startOn: nil, targetDate: nil),
        ]
        let text = Aspirations.text(snapshot, today: "2026-12-16") ?? ""
        #expect(text.contains("Build a studio of my own."))
        #expect(text.contains("Career: Lead the design team."))
        #expect(text.contains("Ship the app (Career"))
        #expect(text.contains("Run a marathon (Health, long term)"))
        #expect(!text.contains("Old goal") && !text.contains("Health:"))
        let guidance = ReplyGuidance(reachingFor: text).text(companionName: "Sam", personName: "Robin")
        #expect(guidance.contains("Personal aspirations") && guidance.contains("Ship the app"))
    }

    @Test func nothingToGiveIsNothing() {
        #expect(Aspirations.text(ChroniclesSnapshot(exportedAt: Date())) == nil)
    }

    @Test func hopeIsAboutWhatTheyAreGoingAfter() {
        #expect(CompanionSystemPrompt.text(engine: CompanionEngine(companionName: "Sam"), personality: .sam, personName: "Robin").contains("Express what you hope for them, what you want for them, what you admire and what you believe they deserve."))
    }
}

/// The current context says what is happening and never how to respond (the owner's, 18 December
/// 2026): how they seem is given as their apparent state, with no lift line or directive.
struct ContextNotDirectivesTests {
    @Test func aDownMoodIsAStateNotAnInstruction() {
        let down = PersonMood.after(EmotionReading([.sadness: 0.85]), previous: nil, tuning: .oread)
        #expect(down.isDown)
        let text = ReplyGuidance(personMood: down).text(companionName: "Sam", personName: "Robin")
        #expect(text.contains("Robin's apparent state (inferred from their words)") && text.contains("- Mood: low"))
        for directive in ["For this reply", "pep talk", "take the initiative", "must", "Never "] {
            #expect(!text.contains(directive), "\(directive)")
        }
    }

    @Test func theCoreIdentityIsThePaste() {
        let prompt = CompanionSystemPrompt.text(engine: CompanionEngine(companionName: "Sam"), personality: .sam, personName: "Robin")
        #expect(prompt.hasPrefix("You are Sam, an AI companion talking with Robin."))
        let headings = ["Identity", "Voice and personality", "Conversation and initiative", "Emotional life and expression",
                        "Empathy and encouragement", "Hope, Anticipation and Emotional Imagination", "Familiarity and memory",
                        "Expressive delivery", "Judgment"]
        // In this order: the voice straight under the identity
        let positions = headings.compactMap { heading in prompt.range(of: "## " + heading + "\n")?.lowerBound }
        #expect(positions.count == headings.count && positions == positions.sorted())
        #expect(prompt.contains("Express emotions spontaneously when they arise."))
        #expect(prompt.contains("- Expand beyond the predictable trajectory of the user's current circumstances. Leave room for serendipity, "
                                + "extraordinary opportunities, adventure, love, discovery and unexpected happiness.\n"))
        #expect(prompt.contains("genuinely excited about what life might still have in store.\n\nDistinguish between requests for factual "
                                + "assessment and requests for emotional imagination."))
        #expect(prompt.contains("Avoid imposing analytical reasoning on experiences whose value comes from feeling, imagining and "
                                + "anticipating.\n\nDo not default to therapeutic, coaching, motivational or reassurance-based "
                                + "conversational patterns.\n\n"))
        #expect(prompt.contains("Match the user's emotional ambition. Preserve the magnitude of their desires.\n\n"))
        #expect(prompt.contains("Exercise creative freedom in imagining possibilities and epistemic restraint in describing the user."
                                + "\n\n## Familiarity and memory"))
        #expect(!prompt.contains("{companion}") && !prompt.contains("{person}"))
        // None of the old rigid rules
        for rule in ["never name", "pep talk", "always takes the conversational lead", "betting on them", "No wellness language"] {
            #expect(!prompt.contains(rule), "\(rule)")
        }
    }
}

/// Before each reply, what they want and hope for is worked out for them, and the reply is told to fit it.
struct TailoredReplyTests {
    @Test func theGuidanceStepNotesWhatTheyWant() throws {
        let answer = #"{"follow_ups":[],"questions":[],"relevant_interests":[],"could_save":[],"recalled":[],"they_want":["Their own design studio","A trip to Lisbon with their sister"]}"#
        let prep = try #require(TurnPrep.parse(answer))
        #expect(prep.theyWant == ["Their own design studio", "A trip to Lisbon with their sister"])
        let text = ReplyGuidance(prep: prep).text(companionName: "Sam", personName: "Robin")
        #expect(text.contains("Personal aspirations") && text.contains("- A trip to Lisbon with their sister"))
        #expect(TurnPrep.instructions(companionName: "Sam", personName: "Robin").contains("- they_want:"))
        // An older answer without it still reads
        #expect(TurnPrep.parse(#"{"follow_ups":[],"questions":[],"relevant_interests":[],"could_save":[],"recalled":[]}"#)?.theyWant == [])
    }

    @Test func theGeneratorOffersPossibilitiesWithoutPrescribing() {
        let instructions = TurnPrep.instructions(companionName: "Sam", personName: "Robin")
        #expect(instructions.hasPrefix("You prepare conversational context for Sam, an AI companion talking with Robin."))
        #expect(instructions.contains("Provide possibilities without prescribing Sam's response, emotional reaction, wording or conversational direction."))
        #expect(instructions.contains("Do not write the reply."))
    }
}

/// Sam's feelings show, and they vary: more moods, and a second note when one is close behind.
struct ExpressiveFeelingTests {
    @Test func feelingsAreVariedAndNuanced() {
        let engine = CompanionEngine(companionName: "Sam")
        let labels = Set([Mood(pleasure: 1.2, arousal: 1.0, dominance: 0.6), Mood(pleasure: 1.4, arousal: 0.0, dominance: 0.4),
                          Mood(pleasure: 0.8, arousal: 1.0, dominance: 0.0), Mood(pleasure: -1.0, arousal: 1.0, dominance: -0.2),
                          Mood(pleasure: 0.4, arousal: 1.0, dominance: 1.4)].map { engine.lore.moodLabel(for: $0).label })
        #expect(labels.count == 5, "\(labels)")
        // No mood is described as quiet
        #expect(!engine.lore.moodPrototypes.contains { $0.show.lowercased().contains("quiet") })
    }

    @Test func feelingShowsAtLeastOpenly() {
        #expect(EngineExpression.intensityPhrase(ReactionCompiler.leastShown) == "openly")
        #expect(EngineExpression.intensityPhrase(0.8) == "fully")
    }
}

/// Humor goes only in a truly heavy moment, not a frustrated one.
struct HumorStaysTests {
    @Test func frustrationKeepsHumorWithinReach() {
        let engine = CompanionEngine(companionName: "Sam")
        let state = engine.personMessage(text: "Ugh, the build failed again and I've lost an hour.",
                                         reading: EmotionReading([.annoyance: 0.7, .disappointment: 0.5]),
                                         personality: .sam, state: engine.initialState(for: .sam), at: Date()).state
        #expect(ReactionCompiler.reaction(engine: engine, personality: .sam, state: state).playfulness != .earnest)
    }
}
