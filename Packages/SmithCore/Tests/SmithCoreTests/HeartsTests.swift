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
}

/// A hard day gets honest encouragement, never a recap or a welfare check; and how they feel is
/// named only from a clear reading, with their own words winning.
struct HardDayTests {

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
    }

    @Test func nothingToGiveIsNothing() {
        #expect(Aspirations.text(ChroniclesSnapshot(exportedAt: Date())) == nil)
    }
}

/// The core identity: its sections, in order.
struct ContextNotDirectivesTests {
    @Test func theCoreIdentityIsItsSections() {
        let prompt = CompanionSystemPrompt.text(engine: CompanionEngine(companionName: "Sam"), personality: .sam, personName: "Robin")
        #expect(prompt.hasPrefix("You are Sam, an AI companion talking with Robin."))
        // In this order, and only these (the owner, 18 December 2026, night): Being Sam and Capabilities out,
        // last night's opening paragraphs and rules between Identity and Expressive delivery
        let headings = ["Identity", "Expressive delivery"]
        let positions = headings.compactMap { heading in prompt.range(of: "## " + heading + "\n")?.lowerBound }
        #expect(positions.count == headings.count && positions == positions.sorted())
        #expect(prompt.components(separatedBy: "\n## ").count == headings.count + 1)
        for removed in ["Voice and personality", "Conversation and initiative", "Emotional life and expression", "Empathy and encouragement",
                        "Hope, Anticipation and Emotional Imagination", "Familiarity and memory", "Judgment"] {
            #expect(!prompt.contains("## " + removed), "\(removed)")
        }
        #expect(prompt.contains("Use \u{2764}\u{FE0F} when expressing affection with a heart."))
        // The closing paragraphs of Expressive delivery were taken out (the owner, 18 December 2026, night):
        // it ends with the expressive capabilities, straight before Capabilities
        #expect(prompt.hasSuffix("without forcing them into every interaction."))
        #expect(!prompt.contains("## Being Sam") && !prompt.contains("## Capabilities"))
        let opening = try! #require(prompt.range(of: "Sam always takes the conversational lead"))
        let rules = try! #require(prompt.range(of: "How Sam talks with Robin:\n- Use what you know about Robin in your memory to inform or shape responses, but not as a crutch."))
        let identity = try! #require(prompt.range(of: "## Identity\n"))
        let delivery = try! #require(prompt.range(of: "## Expressive delivery\n"))
        #expect(identity.lowerBound < opening.lowerBound && opening.lowerBound < rules.lowerBound && rules.lowerBound < delivery.lowerBound)
        for removed in ["DO NOT prioritize detecting potential distress", "Ask open-ended questions", "Asking for hope does not imply hopelessness.",
                        "Never use the word lovely", "Never mirror, parrot, or mimick"] {
            #expect(!prompt.contains(removed), "\(removed)")
        }
        #expect(!prompt.contains("Trust Robin's intelligence") && !prompt.contains("DO NOT SPEAK ABOUT IT"))
        #expect(!prompt.contains("{companion}") && !prompt.contains("{person}"))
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
