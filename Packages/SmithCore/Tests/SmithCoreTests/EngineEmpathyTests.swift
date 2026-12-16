import Foundation
import Testing
@testable import SmithCore

// How Sam takes the person's own feelings, ported from Oread test/empathy.test.js. The lines are
// neutral made-up examples.

@Suite struct EngineEmpathyTests {
    let tuning = EngineTuning.oread
    let engine = CompanionEngine(companionName: "Sam")
    let angryDay = EmotionReading([.anger: 0.8, .annoyance: 0.5, .disappointment: 0.4, .neutral: 0.1])
    let venting = "I'm so angry, I spent all weekend fixing the bike and it still squeaks."
    let aimedAtSam = "I'm so angry at you, Sam."
    /// What an emotion model hears in "I want to be alone": the speaker's desire.
    let wantingToBeAlone = EmotionReading([.desire: 0.54, .neutral: 0.25, .sadness: 0.12])

    @Test func aMessageIsAboutThePersonOnlyWhenItIsNotAimedAtSam() {
        #expect(EmpathyDetectors.isAboutThemselves(venting, companionName: "Sam"))
        #expect(!EmpathyDetectors.isAboutThemselves(aimedAtSam, companionName: "Sam"))
        #expect(!EmpathyDetectors.isAboutThemselves("I can't stand your attitude", companionName: "Sam"))
        #expect(!EmpathyDetectors.isAboutThemselves("Sam, my day was awful", companionName: "Sam"))
    }

    @Test func sayingNoOrSettingALimitIsThePersonsOwn() {
        for boundary in ["no", "No.", "no I am working.", "I don't want to talk about it right now",
                         "stop telling me what to do", "Please don't cook for me, Sam.", "not now", "I'm busy"] {
            #expect(EmpathyDetectors.setsBoundary(boundary), "\(boundary)")
            #expect(EmpathyDetectors.isAboutThemselves(boundary, companionName: "Sam"), "\(boundary)")
        }
        #expect(!EmpathyDetectors.setsBoundary("I know a great place for noodles"))
        #expect(!EmpathyDetectors.setsBoundary("Nobody came to the party"))
    }

    @Test func empathyFollowsRegardFirstThenTemperament() {
        let warm = CompanionPersonality(traitValues: [.communion: 2, .reactivity: -1, .attachmentAvoidance: -1])
        let cold = CompanionPersonality(traitValues: [.communion: -2, .reactivity: 2, .attachmentAvoidance: 2])
        let inLove = tuning.empathy(personality: warm, regard: 2)
        let neutral = tuning.empathy(personality: .neutral, regard: 0)
        #expect(inLove > 0.9)
        #expect(neutral > 0.3 && neutral < 0.5)
        #expect(tuning.empathy(personality: cold, regard: -2) == 0)
        #expect(tuning.empathy(personality: cold, regard: 2) < inLove, "a volatile companion still bristles a bit")
        #expect(tuning.empathy(personality: .neutral, regard: CompanionEngineState.defaultRegard) == 0.65)
    }

    @Test func theMoreSamFeelsForThePersonTheMoreAHardMomentBecomesConcern() {
        let hurt = Appraisal(goalImpact: -0.9, novelty: 0.1, control: -0.6, threat: 0.8, safety: 0, socialMeaning: .hostility)
        let felt = tuning.appraisalAsFelt(hurt, empathy: 1)
        #expect(felt.threat == 0)
        #expect(felt.control == 0)
        #expect(felt.goalImpact > hurt.goalImpact && felt.goalImpact < 0, "concern, not hurt")
        #expect(felt.socialMeaning == .intimacy)
        let asSaid = tuning.appraisalAsFelt(hurt, empathy: 0)
        #expect(asSaid.threat == hurt.threat)
        #expect(asSaid.socialMeaning == .hostility)
        let aimed = tuning.appraisalForCompanion(hurt, messageText: aimedAtSam, companionName: "Sam",
                                                 personality: .neutral, regard: 2, carriesHurt: false)
        #expect(aimed == hurt, "a message aimed at Sam is taken as said")
    }

    @Test func ventingToAFondCompanionLandsAsConcernAndClosenessWithLessStress() {
        func afterVenting(regard: Double, message: String) -> (state: CompanionEngineState, appraisal: Appraisal, before: CompanionEngineState) {
            var state = engine.initialState(for: .neutral)
            state.regard = regard
            let outcome = engine.personMessage(text: message, reading: angryDay, personality: .neutral,
                                               state: state, at: engineTestDate)
            return (outcome.state, outcome.appraisal, state)
        }
        let fond = afterVenting(regard: CompanionEngineState.defaultRegard, message: venting)
        let despising = afterVenting(regard: -2, message: venting)
        #expect(fond.appraisal.socialMeaning == .intimacy)
        #expect(despising.appraisal.socialMeaning != .intimacy)
        #expect(fond.state.stress < despising.state.stress / 2)
        #expect(fond.state.mood.arousal < despising.state.mood.arousal, "the fond one stays calmer")
        #expect(fond.state.lastAppraisal == fond.appraisal)

        let aimed = afterVenting(regard: CompanionEngineState.defaultRegard, message: aimedAtSam)
        #expect(aimed.appraisal.socialMeaning != .intimacy)
        #expect(aimed.state.stress > 0, "anger aimed at Sam still lands on Sam")
    }

    @Test func pushingAwayIsRecognised() {
        for message in ["I want to be alone.", "I want to be alone, Sam.", "Leave me alone.", "Please just go.",
                        "Go away", "I need some space right now", "I don't want you here."] {
            #expect(EmpathyDetectors.pushesAway(message), "\(message)")
        }
        for message in ["no I am working.", "not now", "I just got home", "Let's go to the market",
                        "I was alone all day and it was awful"] {
            #expect(!EmpathyDetectors.pushesAway(message), "\(message)")
        }
    }

    @Test func beingPushedAwayHurtsMoreTheMoreSamCares() {
        let reading = Appraisal(goalImpact: 0.2, safety: 0.3, socialMeaning: .intimacy)
        func felt(_ regard: Double) -> Appraisal {
            tuning.appraisalForCompanion(reading, messageText: "I want to be alone.", companionName: "Sam",
                                         personality: .neutral, regard: regard, carriesHurt: false)
        }
        let inLove = felt(2)
        let neutral = felt(0)
        let despising = felt(-2)
        for taken in [inLove, neutral, despising] {
            #expect(taken.socialMeaning == .rejection)
            #expect(taken.goalImpact < 0)
            #expect(taken.safety == 0)
        }
        #expect(inLove.goalImpact < neutral.goalImpact)
        #expect(neutral.goalImpact < despising.goalImpact)
    }

    @Test func beingPushedAwayLowersSamsMood() {
        let state = engine.initialState(for: .neutral)
        let outcome = engine.personMessage(text: "I want to be alone.", reading: wantingToBeAlone,
                                           personality: .neutral, state: state, at: engineTestDate)
        #expect(outcome.appraisal.socialMeaning == .rejection)
        #expect(outcome.state.mood.pleasure < state.mood.pleasure)
    }

    @Test func blowsAreRecognisedAndPlayOrTalkIsNot() {
        for message in ["*I stomp on your toe as hard as I can*", "*slaps Sam hard*", "*I slap you across the face*",
                        "*I barrel into you and knock you to the floor*", "*stomps on Sam's toe*"] {
            #expect(EmpathyDetectors.strikes(message, companionName: "Sam"), "\(message)")
        }
        for message in ["you hit the nail on the head", "*playfully punches your arm*", "I would never hit you",
                        "hit you up later?", "*I accidentally trip over your foot*", "he slapped her at the party",
                        "I'm so sorry I hit you. Please forgive me.", "I kicked off my shoes and sat next to you"] {
            #expect(!EmpathyDetectors.strikes(message, companionName: "Sam"), "\(message)")
        }
    }

    @Test func aBlowLandsAsHostilityHoweverFlatlyItWasWritten() {
        let flatReading = Appraisal(goalImpact: -0.03, threat: 0.07, safety: 0.05)
        let felt = tuning.appraisalForCompanion(flatReading, messageText: "*I stomp on your toe as hard as I can*",
                                                companionName: "Sam", personality: CompanionPersonality(traitValues: [.communion: 2]),
                                                regard: 2, carriesHurt: false)
        #expect(felt.socialMeaning == .hostility)
        #expect(felt.goalImpact <= -tuning.empathy.struck.hurt)
        #expect(felt.threat >= tuning.empathy.struck.threat)
        #expect(felt.safety == 0)

        func controlWhenStruck(agency: Double) -> Double {
            tuning.appraisalForCompanion(flatReading, messageText: "*slaps Sam hard*", companionName: "Sam",
                                         personality: CompanionPersonality(traitValues: [.agency: agency]),
                                         regard: 0, carriesHurt: false).control
        }
        #expect(controlWhenStruck(agency: 2) > 0, "a commanding companion stands their ground")
        #expect(controlWhenStruck(agency: -2) < 0, "a yielding one feels it is out of their hands")
    }

    @Test func anApologyEasesSamOnlyWhenSamCarriesAHurt() {
        let remorseful = Appraisal(goalImpact: -0.85, control: -0.21, threat: 0.02, safety: 0.11, socialMeaning: .noMeaning,
                                   strongestEmotions: [EmotionScore(emotion: .remorse, score: 0.76),
                                                       EmotionScore(emotion: .sadness, score: 0.5)])
        func felt(carriesHurt: Bool) -> Appraisal {
            tuning.appraisalForCompanion(remorseful, messageText: "I'm so sorry I hit you. Please forgive me.",
                                         companionName: "Sam", personality: .neutral, regard: 2, carriesHurt: carriesHurt)
        }
        let whileHurt = felt(carriesHurt: true)
        #expect(whileHurt.socialMeaning == .repair)
        #expect(whileHurt.goalImpact > 0 && whileHurt.safety > 0.4)
        #expect(whileHurt.threat == 0)
        #expect(felt(carriesHurt: false).socialMeaning != .repair, "with nothing to make up for, an apology is no repair")
    }

    @Test func amendsAreRecognisedByTheirWords() {
        for amends in ["I'm sorry I snapped.", "my bad, that was rude", "Forgive me?", "I didn't mean it like that"] {
            #expect(EmpathyDetectors.makesAmends(amends), "\(amends)")
        }
        // Coming back is not an apology: leaving was never a hurt
        for notAmends in ["Sorry to hear that.", "I'm sorry you're having a rough day.", "Back in a minute.", "What a day.",
                          "I'm back!", "I'm not going anywhere."] {
            #expect(!EmpathyDetectors.makesAmends(notAmends), "\(notAmends)")
        }
    }

    @Test func anApologyHeardOnlyAsSadnessStillEasesTheHurt() {
        let engine = CompanionEngine(companionName: "Sam")
        var state = engine.initialState(for: .sam)
        state = engine.personMessage(text: "Leave me alone.", reading: EmotionReading([.annoyance: 0.6]),
                                     personality: .sam, state: state, at: engineTestDate).state
        state = engine.ownReply(text: "Okay.", reading: EmotionReading([.neutral: 0.9]), personality: .sam,
                                state: state, at: engineTestDate)
        #expect(state.hurt != nil, "being sent away is carried")
        let hurtPleasure = state.mood.pleasure
        // The on-device model hears the apology as sadness, with no remorse at all
        let result = engine.personMessage(text: "I'm sorry I left so abruptly, I was testing.", reading: EmotionReading([.sadness: 0.7, .neutral: 0.3]),
                                          personality: .sam, state: state, at: engineTestDate)
        #expect(result.appraisal.socialMeaning == .repair)
        #expect(result.state.mood.pleasure > hurtPleasure, "the apology eases it")
        // Still carried after one apology, or eased away: either way the reasons no longer say it was being left
        let reasons = FeelingReasons.lines(companionName: "Sam", personName: "Alex", state: result.state).joined(separator: "\n")
        #expect(!reasons.contains("reached Sam as being left"))
        #expect(reasons.contains("an attempt to put things right"))
    }
}
