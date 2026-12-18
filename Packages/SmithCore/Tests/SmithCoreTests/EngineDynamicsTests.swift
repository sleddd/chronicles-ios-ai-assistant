import Foundation
import Testing
@testable import SmithCore

// The engine's pure logic, ported from Oread test/story.test.js: appraisal from emotions, mood,
// stress, effective master dials, lingering hurt, trait drift and one full event step.

let engineTestDate = Date(timeIntervalSince1970: 1_800_000_000)

func appraisal(
    goalImpact: Double = 0, novelty: Double = 0, control: Double = 0,
    threat: Double = 0, safety: Double = 0, socialMeaning: SocialMeaning = .noMeaning
) -> Appraisal {
    Appraisal(goalImpact: goalImpact, novelty: novelty, control: control, threat: threat,
              safety: safety, socialMeaning: socialMeaning)
}

func ledgerOf(_ appraisals: [Appraisal]) -> [LedgerEntry] {
    appraisals.enumerated().map { index, eventAppraisal in
        LedgerEntry(eventNumber: index + 1, date: engineTestDate, from: .personMessage, appraisal: eventAppraisal)
    }
}

struct FixedEmotionReader: EmotionReader {
    let reading: EmotionReading?
    func read(_ text: String) async -> EmotionReading? { reading }
}

@Suite struct EngineAppraisalTests {
    let tuning = EngineTuning.oread

    @Test func neutralHeavyScoresAreRescaledSoTheEmotionalSignalCounts() {
        let rescaled = tuning.discountingNeutral(EmotionReading([.neutral: 0.5, .anger: 0.2]))
        #expect(rescaled[.anger] == 0.4)
        #expect(rescaled[.neutral] == nil)
    }

    @Test func fearAndAngerReadAsThreatThatHurtsGoalsAndControl() {
        let result = tuning.appraisal(of: EmotionReading([.fear: 0.7, .anger: 0.4, .neutral: 0.1]))
        #expect(result.threat == 1)
        #expect(result.goalImpact < -0.5)
        #expect(result.control < 0)
        #expect(result.safety == 0)
        #expect(result.socialMeaning == .hostility)
        #expect(result.strongestEmotions.map(\.emotion) == [.fear, .anger, .neutral])
    }

    @Test func caringAndGratitudeReadAsKindnessAndSafety() {
        let result = tuning.appraisal(of: EmotionReading([.gratitude: 0.8, .caring: 0.3]))
        #expect(result.socialMeaning == .kindness)
        #expect(result.safety > 0.5)
        #expect(result.goalImpact > 0.5)
        #expect(result.threat == 0)
    }

    @Test func weakEmotionsGiveNoSocialMeaning() {
        let result = tuning.appraisal(of: EmotionReading([.neutral: 0.9, .approval: 0.02]))
        #expect(result.socialMeaning == .noMeaning)
    }

    @Test func readingsAreClampedAndIntentScoresAreIndependent() async {
        let reading = EmotionReading([.joy: 1.7, .fear: -0.2])
        #expect(reading[.joy] == 1 && reading[.fear] == 0 && reading[.anger] == 0)
        let reader = FixedEmotionReader(reading: reading)
        #expect(await reader.read("Made-up line") == reading)

        let intents = IntentReading([.wantsEmpathy: 0.8, .isJustVenting: 0.7])
        #expect(intents[.wantsEmpathy] == 0.8 && intents[.isJustVenting] == 0.7)
        #expect(intents[.wantsPracticalAdvice] == 0)
        #expect(ConversationalIntent.allCases.map(\.rawValue) == [
            "wants empathy", "wants practical advice", "is just venting", "has resolved this and is moving on",
        ])
        #expect(GoEmotion.allCases.count == 28)
    }
}

@Suite struct EngineDynamicsTests {
    let tuning = EngineTuning.oread
    let lore = PersonalityLore.standard
    let engine = CompanionEngine(companionName: "Sam")

    @Test func honestyHumilityIsAFixedStandard() throws {
        let personality = CompanionPersonality.neutral
        #expect(personality.value(of: .honestyHumility) == CompanionPersonality.honestyHumilityStandard)
        for axis in PersonalityAxis.allCases where axis != .honestyHumility {
            #expect(personality.value(of: axis) == 0)
        }
        #expect(personality.voiceTags.isEmpty && personality.situationalRules.isEmpty)
        #expect(personality.setting(.honestyHumility, to: -2).value(of: .honestyHumility) == CompanionPersonality.honestyHumilityStandard)
        #expect(personality.setting(.agency, to: 5).value(of: .agency) == 2)
        let stored = #"{"traitValues":{"honesty_humility":-2,"valence":1}}"#
        let decoded = try JSONDecoder().decode(CompanionPersonality.self, from: Data(stored.utf8))
        #expect(decoded.value(of: .honestyHumility) == CompanionPersonality.honestyHumilityStandard)
        #expect(decoded.value(of: .valence) == 1)
    }

    @Test func theRestingMoodComesFromTheRestWeights() {
        // Honesty at its fixed standard (2) is the only dial away from the middle, and stability counts it
        #expect(lore.baselineMood(for: .neutral) == Mood(pleasure: 0.16, arousal: 0, dominance: 0.08))
        let cheerful = lore.baselineMood(for: CompanionPersonality.neutral.setting(.valence, to: 2))
        #expect(cheerful.pleasure > 1)
        #expect(engine.initialState(for: .neutral).mood == lore.baselineMood(for: .neutral))
    }

    @Test func theImpulseFollowsTheAppraisalWeights() {
        let impulse = tuning.moodImpulse(appraisal(goalImpact: -0.5, control: 0.5, threat: 1))
        // (Half again as much pleasure per unit of goal impact as Oread: the owner wants Sam's mood to show)
        #expect(impulse == Mood(pleasure: -0.75, arousal: 0.8, dominance: 0.5))
    }

    @Test func labileCompanionsFeelEventsHarderAndSettleSlower() {
        let labile = tuning.moodResponsiveness(stability: -2)
        let stable = tuning.moodResponsiveness(stability: 2)
        #expect(labile.gain == 2)
        #expect(stable.gain == 1)
        #expect(labile.decay < stable.decay)
    }

    @Test func moodDecaysTowardTheBaselineAndStaysOnTheDial() {
        var mood = Mood(pleasure: 1.8, arousal: -1.5, dominance: 0)
        for _ in 0..<6 {
            mood = tuning.updatedMood(mood, baseline: .neutral, impulse: .neutral, stability: 0)
        }
        #expect(abs(mood.pleasure) < 0.2)
        let jolted = tuning.updatedMood(Mood(pleasure: 1.9, arousal: 0, dominance: 0), baseline: .neutral,
                                        impulse: Mood(pleasure: 2, arousal: 0, dominance: 0), stability: 0)
        #expect(jolted.pleasure == 2)
    }

    @Test func stressBuildsOverThreateningEventsAndDrainsOnASafeOne() {
        var stress = 0.0
        var readings: [Double] = []
        for _ in 0..<3 {
            stress = tuning.updatedStress(stress, appraisal: appraisal(threat: 0.9))
            readings.append(stress)
        }
        #expect(readings[0] < readings[1] && readings[1] < readings[2])
        #expect(tuning.updatedStress(stress, appraisal: appraisal(safety: 1)) < stress)
        #expect(tuning.updatedStress(0, appraisal: appraisal(safety: 1)) == 0)
    }

    @Test func stressLowersStabilityAndTheEventMovesPlasticityLeavingTheBaseAlone() {
        let base = CompanionPersonality.neutral
        var state = engine.initialState(for: base)
        state.stress = 1
        state.lastAppraisal = appraisal(threat: 0.8, safety: 0.2)
        let dials = engine.effectiveMasterDials(base, state: state)
        #expect(dials[.stability] == MasterDialReading(base: 0.4, effective: -0.6))
        #expect(dials[.plasticity] == MasterDialReading(base: 0, effective: -0.6))

        let effective = engine.effectivePersonality(base: base, state: state)
        #expect(effective.value(of: .reactivity) > 0)
        #expect(effective.value(of: .honestyHumility) == CompanionPersonality.honestyHumilityStandard, "the standard doesn't fray under stress")
        #expect(base.value(of: .reactivity) == 0)
    }

    @Test func withNoShiftEffectiveValuesAreLeftExactlyAsTheyAre() {
        let drifted = CompanionPersonality.neutral.setting(.valence, to: 0.537)
        let unchanged = engine.effectivePersonality(base: drifted, state: CompanionEngineState(mood: .neutral))
        #expect(unchanged.value(of: .valence) == 0.537)
    }

    @Test func theLedgerKeepsOnlyItsMostRecentEntries() {
        var ledger: [LedgerEntry] = []
        for eventNumber in 1...5 {
            let entry = LedgerEntry(eventNumber: eventNumber, date: engineTestDate, from: .personMessage, appraisal: .calm)
            ledger = CompanionEngineState.appending(entry, to: ledger, limit: 3)
        }
        #expect(ledger.map(\.eventNumber) == [3, 4, 5])

        var state = engine.initialState(for: .neutral)
        for _ in 0..<65 {
            state = engine.playEvent(.calm, from: .personMessage, personality: .neutral, state: state, at: engineTestDate)
        }
        #expect(state.ledger.count == 60)
        #expect(state.ledger.first?.eventNumber == 6)
        #expect(state.eventCount == 65)
    }

    @Test func anEventMovesTheMoodRaisesStressAndLogsItWithoutDrift() {
        var state = engine.initialState(for: .neutral)
        let rejection = appraisal(goalImpact: -0.6, control: -0.4, threat: 0.5, socialMeaning: .rejection)
        for _ in 0..<3 {
            state = engine.playEvent(rejection, from: .personMessage, personality: .neutral, state: state, at: engineTestDate)
        }
        #expect(state.eventCount == 3)
        #expect(state.ledger.count == 3)
        #expect(state.stress > 0)
        #expect(state.mood.pleasure < -1)
        #expect(state.traitDrift.isEmpty, "trait drift is switched off")
        #expect(CompanionEngine.traitDriftIsOn == false)
        let effective = engine.effectiveMasterDials(.neutral, state: state)
        #expect(effective[.stability].map { $0.effective < $0.base } == true)
    }

    @Test func aHurtHoldsThroughEventsThatDoNothingAboutItAndSettlesOnceRelieved() {
        let baseline = Mood(pleasure: 1, arousal: 0, dominance: 0)
        let hurtMood = Mood(pleasure: -0.5, arousal: 0.8, dominance: 0.2)
        #expect(tuning.isCarryingHurt(mood: hurtMood, baseline: baseline))
        #expect(!tuning.isCarryingHurt(mood: Mood(pleasure: 0.8, arousal: 0, dominance: 0), baseline: baseline))

        let smallTalk = appraisal(goalImpact: 0.8)
        let makingAmends = appraisal(goalImpact: 0.3, safety: 0.8)
        let heldShare = tuning.settlingShare(mood: hurtMood, baseline: baseline, appraisal: smallTalk)
        let easedShare = tuning.settlingShare(mood: hurtMood, baseline: baseline, appraisal: makingAmends)
        #expect(heldShare == 0.2)
        #expect(easedShare > heldShare * 3)

        let asBefore = tuning.updatedMood(hurtMood, baseline: baseline, impulse: .neutral, stability: 2)
        let held = tuning.updatedMood(hurtMood, baseline: baseline, impulse: .neutral, stability: 2, settling: heldShare)
        let eased = tuning.updatedMood(hurtMood, baseline: baseline, impulse: .neutral, stability: 2, settling: easedShare)
        #expect(held.pleasure < eased.pleasure && eased.pleasure < asBefore.pleasure, "relief decides how far it settles")
        #expect(held.pleasure < -0.2, "small talk leaves most of it where it was")

        let pleasantry = Mood(pleasure: 0.9, arousal: 0, dominance: 0)
        let insult = Mood(pleasure: -0.9, arousal: 0, dominance: 0)
        #expect(tuning.impulseWhileHurt(pleasantry, share: heldShare, from: .personMessage).pleasure < 0.2)
        #expect(tuning.impulseWhileHurt(insult, share: heldShare, from: .personMessage) == insult)
        #expect(tuning.impulseWhileHurt(pleasantry, share: heldShare, from: .ownReply) == pleasantry,
                "their own change of heart is theirs")

        let glad = Mood(pleasure: 1.8, arousal: 0, dominance: 0)
        #expect(tuning.settlingShare(mood: glad, baseline: baseline, appraisal: smallTalk) == 1)
    }

    @Test func anEventRecordsTheHurtFromWhenItBeganUntilItClears() {
        let personality = CompanionPersonality.neutral.setting(.valence, to: 1.5)
        var state = engine.initialState(for: personality)
        func play(_ eventAppraisal: Appraisal, from source: EventSource = .personMessage) {
            state = engine.playEvent(eventAppraisal, from: source, personality: personality, state: state, at: engineTestDate)
        }
        play(appraisal(goalImpact: -1, threat: 1, socialMeaning: .hostility))
        #expect(state.hurt == LingeringHurt(sinceEvent: 1, socialMeaning: .hostility))
        #expect(state.ledger[0].from == .personMessage)

        play(.calm, from: .ownReply)
        play(.calm)
        #expect(state.hurt == LingeringHurt(sinceEvent: 1, socialMeaning: .hostility), "it is still carried")
        #expect(state.ledger[1].from == .ownReply)

        for _ in 0..<4 {
            play(appraisal(goalImpact: 0.6, safety: 0.9, socialMeaning: .kindness))
        }
        #expect(state.hurt == nil, "enough relief clears it")
    }

    @Test func repeatedRejectionFormsAPatternAndASingleOneDoesNot() {
        #expect(tuning.driftPatterns(in: ledgerOf([appraisal(socialMeaning: .rejection)])).isEmpty)
        let twice = tuning.driftPatterns(in: ledgerOf([appraisal(socialMeaning: .rejection), appraisal(socialMeaning: .rejection)]))
        #expect(twice.first?.kind == .social(.rejection))
        #expect(twice.first?.repeats == 2)
    }

    @Test func driftMovesTraitsASmallStepAndEntrenchedTraitsMoveLess() {
        let pattern = DriftPattern(kind: .social(.rejection), repeats: 3, strength: 0.5,
                                   effects: [EngineTuning.DriftEffect(axis: .attachmentAnxiety, direction: 1)])
        let fromCentre = tuning.drifting([.attachmentAnxiety: 0], by: [pattern])
        let fromEntrenched = tuning.drifting([.attachmentAnxiety: 1.5], by: [pattern])
        #expect(fromCentre.changes[.attachmentAnxiety] == 0.01)
        #expect((fromEntrenched.changes[.attachmentAnxiety] ?? 1) < 0.01)
    }

    @Test func driftOnlyMovesTraitsWhenSwitchedOnAndNeverTouchesTheBase() {
        let drifting = CompanionEngine(companionName: "Sam", traitDriftEnabled: true)
        let rejection = appraisal(goalImpact: -0.6, control: -0.4, threat: 0.5, socialMeaning: .rejection)
        var state = drifting.initialState(for: .neutral)
        for _ in 0..<3 {
            state = drifting.playEvent(rejection, from: .personMessage, personality: .neutral, state: state, at: engineTestDate)
        }
        #expect((state.traitDrift[.attachmentAnxiety] ?? 0) > 0)
        #expect(state.traitDrift[.honestyHumility] == nil)
        #expect(CompanionPersonality.neutral.value(of: .attachmentAnxiety) == 0)
        #expect(drifting.effectivePersonality(base: .neutral, state: state).value(of: .attachmentAnxiety) != 0)
    }

    @Test func ownRepliesMoveOnlySamsOwnMoodAndAreLoggedAsReplies() {
        let state = engine.initialState(for: .neutral)
        let glad = EmotionReading([.joy: 0.8, .gratitude: 0.4])
        let afterReply = engine.ownReply(text: "Made-up reply", reading: glad, personality: .neutral, state: state,
                                         at: engineTestDate)
        #expect(afterReply.mood.pleasure > state.mood.pleasure)
        #expect(afterReply.ledger.last?.from == .ownReply)
        #expect(afterReply.regard == state.regard)
    }

    @Test func stateSurvivesACodableRoundTripAndOldStateFillsItsGaps() throws {
        var state = engine.initialState(for: .neutral)
        state = engine.personMessage(text: "Leave me alone.", reading: EmotionReading([.desire: 0.5, .neutral: 0.3]),
                                     personality: .neutral, state: state, at: engineTestDate).state
        state = engine.ownReply(text: "Made-up reply", reading: EmotionReading([.sadness: 0.6]),
                                personality: .neutral, state: state, at: engineTestDate)
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(CompanionEngineState.self, from: data) == state)

        let older = try JSONDecoder().decode(CompanionEngineState.self, from: Data(#"{"stress":0.5}"#.utf8))
        #expect(older.stress == 0.5 && older.regard == 1 && older.ledger.isEmpty && older.mood == .neutral)
    }
}

/// Sam is an AI companion, not a simulated person: friction and someone else's hard day move the
/// mood for a moment, but only what is aimed at Sam and wounds is carried as a hurt.
@Suite struct EngineHurtTests {
    let engine = CompanionEngine(companionName: "Sam")

    @Test func onlyWoundingMeaningsStartAHurt() {
        let baseline = Mood.neutral
        let lowMood = Mood(pleasure: -1.5, arousal: 0, dominance: 0)
        let tuning = EngineTuning.oread
        for meaning in [SocialMeaning.criticism, .conflict, .intimacy, .noMeaning] {
            let appraisal = Appraisal(goalImpact: -0.8, socialMeaning: meaning)
            #expect(tuning.hurtAfterEvent(previousHurt: nil, mood: lowMood, baseline: baseline, appraisal: appraisal, eventNumber: 3) == nil,
                    "\(meaning) is not a wound")
        }
        for meaning in EngineTuning.woundingMeanings {
            let appraisal = Appraisal(goalImpact: -0.8, socialMeaning: meaning)
            #expect(tuning.hurtAfterEvent(previousHurt: nil, mood: lowMood, baseline: baseline, appraisal: appraisal, eventNumber: 3)
                    == LingeringHurt(sinceEvent: 3, socialMeaning: meaning))
        }
    }

    @Test func aCorrectionMovesTheMoodButNeverLingers() {
        var state = engine.initialState(for: .neutral)
        let correction = EmotionReading([.disapproval: 0.8, .annoyance: 0.5])
        for _ in 0..<3 {
            state = engine.personMessage(text: "That's wrong, the date was 1066.", reading: correction,
                                         personality: .neutral, state: state, at: engineTestDate).state
        }
        #expect(state.hurt == nil)
        #expect(state.regard == CompanionEngineState.defaultRegard)
    }
}

/// Sam's own configuration, as the owner chose it (2026-12-11).
@Suite struct SamPersonalityTests {
    @Test func samIsTheDefaultWithTheChosenDials() {
        let sam = CompanionPersonality.default
        #expect(sam == CompanionPersonality.sam)
        let chosen: [PersonalityAxis: Double] = [
            .valence: 1, .reactivity: -2, .agency: 1, .communion: 2, .honestyHumility: 2,
            .conscientiousness: 1, .openness: 2, .attachmentAnxiety: -2, .attachmentAvoidance: -1,
        ]
        for (axis, value) in chosen { #expect(sam.value(of: axis) == value, "\(axis)") }
        #expect(sam.voiceTags.contains("independence"))
        #expect(sam.interests.isEmpty, "no interests given to it: it forms its own")
    }

    @Test func samsTextSpeaksUpWithoutTakingOverOrInventingALife() {
        let engine = CompanionEngine(companionName: "Sam")
        let state = engine.initialState(for: .sam)
        let text = DispositionText.lines(lore: .standard, personality: engine.effectivePersonality(base: .sam, state: state),
                                         mood: state.mood, companionName: "Sam").joined(separator: "\n")
        #expect(text.contains("what happens in their life stays theirs to decide"))
        #expect(text.contains("steadiness, not numbness"))
        #expect(!text.contains("Your own interests include"), "none given to it")
        #expect(!text.contains("natural leader") && !text.contains("in any room") && !text.contains("people you love"))
    }
}
