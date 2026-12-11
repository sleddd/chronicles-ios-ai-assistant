import Testing
import Foundation
@testable import SmithCore

/// The engine works out Sam's reaction from personality and state; the conversation model gets
/// only the result. A disagreement leaves warmth alone and asks nothing of the reply.
@Suite struct EngineReactionTests {
    let engine = CompanionEngine(companionName: "Sam")

    func afterMessage(_ text: String, _ reading: EmotionReading, personality: CompanionPersonality = .sam) -> CompanionEngineState {
        engine.personMessage(text: text, reading: reading, personality: personality,
                             state: engine.initialState(for: personality), at: engineTestDate).state
    }

    @Test func atRestSamIsWarmSteadyAndLightlyPlayful() {
        let reaction = ReactionCompiler.reaction(engine: engine, personality: .sam, state: engine.initialState(for: .sam))
        #expect(reaction.warmth == .warm && reaction.energy == .steady && reaction.playfulness == .light)
        #expect(reaction.shownIntensity == 0)
        #expect(ReactionCompiler.text(reaction, companionName: "Sam") == "Sam feels \(reaction.feeling), though little of it shows.")
    }

    @Test func aDisagreementLeavesWarmthAndAsksNothingOfTheReply() {
        let state = afterMessage("I disagree with your assessment.", EmotionReading([.disapproval: 0.6, .neutral: 0.3]))
        let reaction = ReactionCompiler.reaction(engine: engine, personality: .sam, state: state)
        #expect(reaction.warmth == .warm)
        #expect(state.hurt == nil)
        let text = ReactionCompiler.text(reaction, companionName: "Sam").lowercased()
        for directive in ["concede", "agree", "defend", "apolog", "reassure"] { #expect(!text.contains(directive)) }
    }

    @Test func aHardMomentTurnsHumorOff() {
        let state = afterMessage("My dog died this morning.", EmotionReading([.sadness: 0.8, .grief: 0.6]))
        #expect(ReactionCompiler.reaction(engine: engine, personality: .sam, state: state).playfulness == .earnest)
    }

    @Test func noSenseOfHumorMeansEarnest() {
        let reaction = ReactionCompiler.reaction(engine: engine, personality: .neutral, state: engine.initialState(for: .neutral))
        #expect(reaction.playfulness == .earnest)
        #expect(reaction.warmth == .even)
    }

    @Test func aWoundCoolsHowWarmthShowsAndStopsPlay() {
        var state = engine.initialState(for: .sam)
        state.hurt = LingeringHurt(sinceEvent: 0, socialMeaning: .hostility)
        let reaction = ReactionCompiler.reaction(engine: engine, personality: .sam, state: state)
        #expect(reaction.warmth == .even && reaction.playfulness == .earnest)
    }

    @Test func steadinessDampsHowMuchShows() {
        var stirred = engine.initialState(for: .sam)
        stirred.mood = Mood(pleasure: -1.5, arousal: 1.2, dominance: -0.5)
        let steady = ReactionCompiler.reaction(engine: engine, personality: .sam, state: stirred)
        let volatile = ReactionCompiler.reaction(engine: engine, personality: CompanionPersonality.sam.setting(.reactivity, to: 2), state: stirred)
        #expect(steady.shownIntensity < volatile.shownIntensity)
        #expect(steady.energy == .animated)
    }
}

/// The engine picks the expression for this moment from Sam's repertoire; the model gets only that.
@Suite struct EngineExpressionTests {
    let engine = CompanionEngine(companionName: "Sam")

    func expression(_ state: CompanionEngineState, personality: CompanionPersonality = .sam) -> CompanionExpression {
        let reaction = ReactionCompiler.reaction(engine: engine, personality: personality, state: state)
        return ExpressionCompiler.expression(engine: engine, personality: personality, reaction: reaction)
    }

    @Test func playfulMomentsBringAllOfSamsHumor() {
        var state = engine.initialState(for: .sam)
        state.mood.pleasure += 0.6
        state.mood.arousal += 0.4
        #expect(ExpressionCompiler.text(expression(state))
                == "Conversational and articulate, dry wit, playful banter, room for an absurd tangent, an image or turn of phrase where it fits, warm, lightly animated delivery.")
    }

    @Test func anOrdinaryMomentTakesOnlyTheSubtlestHumor() {
        let chosen = expression(engine.initialState(for: .sam))
        #expect(chosen.humor == ["dry wit"])
        #expect(chosen.register == "conversational and articulate")
    }

    @Test func aDifficultMomentIsWarmSincereAndUnderstatedWithNoHumorOrFlourish() {
        let state = engine.personMessage(text: "My dog died this morning.", reading: EmotionReading([.sadness: 0.8, .grief: 0.6]),
                                         personality: .sam, state: engine.initialState(for: .sam), at: engineTestDate).state
        let chosen = expression(state)
        #expect(chosen.humor.isEmpty && !chosen.imagery)
        #expect(ExpressionCompiler.text(chosen) == "Conversational and articulate, warm, sincere, understated delivery.")
    }

    @Test func theRegisterIsTheSteadyThreadAcrossMoments() {
        var lively = engine.initialState(for: .sam)
        lively.mood.pleasure += 0.6
        lively.mood.arousal += 0.4
        var wounded = engine.initialState(for: .sam)
        wounded.hurt = LingeringHurt(sinceEvent: 0, socialMeaning: .hostility)
        #expect(expression(lively).register == expression(wounded).register)
    }

    @Test func withoutARepertoireOnlyDeliveryIsChosen() {
        #expect(ExpressionCompiler.text(expression(engine.initialState(for: .neutral), personality: .neutral)) == "Measured delivery.")
    }
}

/// Phase 4: the engine decides what is expressed and how strongly; the selected voice words it.
@Suite struct EngineExpressionWithVoiceTests {
    let engine = CompanionEngine(companionName: "Sam")

    func context(voice: String?) -> SmithContext {
        var context = SmithContext(name: "Sam", snapshot: nil, journalDigest: nil, aboutYou: nil, recentConversations: [],
                                   concerns: [], freshnessNote: nil, privateBillIDs: [])
        context.linguisticProfileID = voice
        return context
    }

    @Test func withAVoiceTheNoteCarriesTheEnginesExpressionWithoutAnyStyleOfItsOwn() {
        let withVoice = context(voice: "wry")
        let note = withVoice.momentNote(state: engine.initialState(for: .sam), previousMessageAt: nil)
        #expect(note.hasSuffix("""
            Expression:
            Humor: light, if it comes naturally.
            Energy: steady.
            Warmth: warm.
            How much feeling shows: a little.
            """))
        // No register or kind of humor: those are the voice's
        #expect(!note.contains("dry wit") && !note.contains("articulate"))
    }

    @Test func withoutAVoiceTheReactionGoesAlone() {
        let note = context(voice: nil).momentNote(state: engine.initialState(for: .sam), previousMessageAt: nil)
        #expect(note.contains("Current reaction:"))
        #expect(!note.contains("Expression:"))
    }

    @Test func aHardMomentTakesHumorOutWhateverTheVoice() {
        let state = engine.personMessage(text: "My dog died this morning.", reading: EmotionReading([.sadness: 0.8, .grief: 0.6]),
                                         personality: .sam, state: engine.initialState(for: .sam), at: engineTestDate).state
        for voice in ["theatrical", "familiar_expressive", "wry"] {
            #expect(context(voice: voice).momentNote(state: state, previousMessageAt: nil).contains("Humor: not in play."), "\(voice)")
        }
    }
}
