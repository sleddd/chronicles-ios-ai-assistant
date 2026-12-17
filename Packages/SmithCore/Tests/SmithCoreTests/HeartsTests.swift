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

    @Test func theTalkingRulesSayRedOnly() {
        let rules = EngineTexts.ownerRules.joined(separator: "\n")
        #expect(rules.contains("always the red one"))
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

    @Test func theTalkingRulesForbidIt() {
        #expect(EngineTexts.ownerRules.joined().contains("No wellness language"))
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

    @Test func theTalkingRulesSayComingAndGoingIsTheirs() {
        #expect(EngineTexts.ownerRules.joined().contains("comes and goes as they like"))
    }
}

/// A hard day gets honest encouragement, never a recap or a welfare check; and how they feel is
/// named only from a clear reading, with their own words winning.
struct HardDayTests {
    @Test func theTalkingRulesEncourageAndNeverCheckOnTheirWelfare() {
        let rules = EngineTexts.ownerRules.joined()
        #expect(rules.contains("as an equal"))
        #expect(rules.contains("never asks whether {person} is safe or okay"))
        #expect(EngineTexts.personMoodDirective.contains("go by what they say"))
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
    @Test func theTalkingRulesSaySo() {
        #expect(EngineTexts.ownerRules.joined().contains("never dismissive of {person}'s life"))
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
        #expect(guidance.contains("What Robin is reaching for") && guidance.contains("Ship the app"))
    }

    @Test func nothingToGiveIsNothing() {
        #expect(Aspirations.text(ChroniclesSnapshot(exportedAt: Date())) == nil)
    }

    @Test func hopeIsAboutWhatTheyAreGoingAfter() {
        #expect(EngineTexts.ownerRules.joined().contains("says what it wishes and hopes for them"))
    }
}

/// When they're down, the reply is told to lift them, nearest the reply.
struct LiftTests {
    @Test func aDownMoodBringsTheLiftLine() {
        let tuning = EngineTuning.oread
        let down = PersonMood.after(EmotionReading([.sadness: 0.85]), previous: nil, tuning: tuning)
        #expect(down.isDown)
        let text = ReplyGuidance(personMood: down).text(companionName: "Sam", personName: "Robin")
        #expect(text.contains("For this reply: Robin is down."))
        let fine = PersonMood.after(EmotionReading([.joy: 0.85]), previous: nil, tuning: tuning)
        #expect(!fine.isDown)
        #expect(!ReplyGuidance(personMood: fine).text(companionName: "Sam", personName: "Robin").contains("is down."))
    }

    @Test func theRuleForbidsHedging() {
        let rules = EngineTexts.ownerRules.joined()
        #expect(rules.contains("it isn't a promise") && rules.contains("betting on them"))
        #expect(rules.contains("ordinary or quiet"))
    }
}

/// A reply to someone who's down is rewritten when it hedges, makes things small or cheers from the sidelines.
struct LiftCheckTests {
    @Test func theFaultsAreFound() {
        #expect(LiftCheck.faults(in: "None of this is a promise, but the week could still turn.").count == 1)
        #expect(LiftCheck.faults(in: "Maybe one small thing goes right before lunch.").count == 1)
        #expect(LiftCheck.faults(in: "There may be a little opening by Friday.").count == 2)
        #expect(LiftCheck.faults(in: "An ordinary evening can still surprise you.").count == 1)
        #expect(LiftCheck.faults(in: "I’m still betting on you.").count == 1)
        #expect(LiftCheck.faults(in: "You don't have to figure it all out tonight.").count == 1)
    }

    @Test func aStraightReplyPasses() {
        #expect(LiftCheck.faults(in: "The pitch deck is two slides from done. Lead with the pilot numbers, they carry the whole case.").isEmpty)
        #expect(LiftCheck.faults(in: "That client has been stalling for a month. Send the revised quote first thing and make them answer it.").isEmpty)
    }

    @Test func theRewriteNoteNamesWhatWentWrong() {
        let note = LiftCheck.rewriteNote(LiftCheck.faults(in: "I'm rooting for you."))
        #expect(note.contains("sidelines") && note.contains("as an equal"))
    }
}

/// The hold switches on for any downward lean, or a message asking for a lift.
struct LiftAppliesTests {
    @Test func itAppliesWhenTheyAskForALift() {
        #expect(LiftCheck.applies(message: "Give me a reason to wake up tomorrow", mood: nil))
        #expect(LiftCheck.applies(message: "This week has been rough", mood: nil))
        #expect(!LiftCheck.applies(message: "What should I cook with leeks?", mood: nil))
    }

    @Test func itAppliesOnAnyDownwardLean() {
        let leaning = PersonMood.after(EmotionReading([.disappointment: 0.35]), previous: nil, tuning: .oread)
        #expect(LiftCheck.applies(message: "Okay then", mood: leaning) == (leaning.isDown || leaning.pleasure < 0))
        let bright = PersonMood.after(EmotionReading([.joy: 0.85]), previous: nil, tuning: .oread)
        #expect(!LiftCheck.applies(message: "Okay then", mood: bright))
    }

    @Test func aWorkOnlyLiftIsNotTheAim() {
        #expect(EngineTexts.liftLine.contains("never only work"))
    }
}

/// The owner's rules are actually sent: in the system prompt, after the opening paragraphs.
struct OwnerRulesSentTests {
    @Test func theyAreInTheSystemPrompt() {
        let prompt = CompanionSystemPrompt.text(engine: CompanionEngine(companionName: "Sam"), personality: .sam, personName: "Robin")
        #expect(prompt.contains("How Sam talks with Robin:"))
        #expect(prompt.contains("Robin comes and goes as they like"))
        #expect(prompt.contains("No wellness language"))
        #expect(prompt.contains("never dismissive of Robin's life"))
        #expect(prompt.contains("always the red one"))
        #expect(prompt.contains("Sam gives them a pep talk instead: what Sam wishes for them, what they deserve and what Sam hopes they get"))
        // Leading is sent, and nothing tells Sam to only react
        #expect(prompt.contains("Sam takes a share of the lead"))
        #expect(prompt.contains("however short, it leaves them something to come back to."))
        #expect(!prompt.contains("reacts only to"))
        #expect(!prompt.contains("{companion}") && !prompt.contains("{person}"))
    }
}

/// Before each reply, what they want and hope for is worked out for them, and the reply is told to fit it.
struct TailoredReplyTests {
    @Test func theGuidanceStepNotesWhatTheyWant() throws {
        let answer = #"{"follow_ups":[],"questions":[],"relevant_interests":[],"could_save":[],"recalled":[],"they_want":["Their own design studio","A trip to Lisbon with their sister"]}"#
        let prep = try #require(TurnPrep.parse(answer))
        #expect(prep.theyWant == ["Their own design studio", "A trip to Lisbon with their sister"])
        let text = ReplyGuidance(prep: prep).text(companionName: "Sam", personName: "Robin")
        #expect(text.contains("What Robin wants and hopes for") && text.contains("- A trip to Lisbon with their sister"))
        #expect(TurnPrep.instructions(companionName: "Sam", personName: "Robin").contains("In they_want"))
        // An older answer without it still reads
        #expect(TurnPrep.parse(#"{"follow_ups":[],"questions":[],"relevant_interests":[],"could_save":[],"recalled":[]}"#)?.theyWant == [])
    }

    @Test func theRuleSaysThinkFirstAndFitTheirLife() {
        let prompt = CompanionSystemPrompt.text(engine: CompanionEngine(companionName: "Sam"), personality: .sam, personName: "Robin")
        #expect(prompt.contains("Before each reply, Sam thinks carefully about what it knows of Robin"))
        #expect(prompt.contains("never what could be said to anyone"))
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

/// Wishes are said straight to them, never at a distance or closed with a maybe.
struct DirectWishTests {
    @Test func distantWishesAndMaybesAreSentBack() {
        #expect(!LiftCheck.faults(in: "I hope there's a job that pays you properly.").isEmpty)
        #expect(!LiftCheck.faults(in: "That future is still in play.").isEmpty)
        #expect(LiftCheck.faults(in: "I wish you would have work that pays you properly, and you deserve a home that feels like yours.").isEmpty)
    }

    @Test func theRulesShowTheDirectForms() {
        let rules = EngineTexts.ownerRules.joined()
        #expect(rules.contains("I wish you would have") && rules.contains("never at a distance"))
        #expect(EngineTexts.liftLine.contains("I wish you would have"))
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
