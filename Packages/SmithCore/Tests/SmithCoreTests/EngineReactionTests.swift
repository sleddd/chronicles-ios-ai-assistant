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
        // Even at rest a fair share shows (never a closed book), and the mood has a second note to it
        #expect(reaction.shownIntensity == ReactionCompiler.leastShown)
        #expect(reaction.feeling.contains(", with something "))
        #expect(ReactionCompiler.text(reaction, companionName: "Sam") == "Sam feels \(reaction.feeling). Sam's energy right now is steady.")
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
            Warmth: warm.
            How much feeling shows: openly.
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

/// Empathy: when the message is about them, Sam feels for them or shares in it, by name.
@Suite struct EngineEmpathyReactionTests {
    let engine = CompanionEngine(companionName: "Sam")

    func reactionText(after message: String, _ reading: EmotionReading) -> String {
        let state = engine.personMessage(text: message, reading: reading, personality: .sam,
                                         state: engine.initialState(for: .sam), at: engineTestDate).state
        return ReactionCompiler.text(ReactionCompiler.reaction(engine: engine, personality: .sam, state: state),
                                     companionName: "Sam", personName: "Alex")
    }

    @Test func aHardDayIsFeltForByName() {
        let text = reactionText(after: "Three hours on one bug and it was a missing variable.", EmotionReading([.annoyance: 0.8, .disappointment: 0.4]))
        #expect(text.contains(", and feels for Alex, who sounds frustrated"))
    }

    @Test func goodNewsIsSharedIn() {
        let text = reactionText(after: "I got the job!", EmotionReading([.excitement: 0.85, .joy: 0.6]))
        #expect(text.contains(", and shares in Alex's excitement"))
    }

    @Test func somethingAimedAtSamIsNotSharedIn() {
        let text = reactionText(after: "You got that completely wrong.", EmotionReading([.annoyance: 0.8]))
        #expect(!text.contains("feels for") && !text.contains("shares in"))
    }

    @Test func theFallbackReadingHearsGoodAndBad() {
        #expect(SentimentEmotionReader.reading(of: "This is wonderful, I'm so happy!")[.joy] > 0)
        #expect(SentimentEmotionReader.reading(of: "This is awful and I hate it.")[.sadness] > 0)
    }
}

/// The companion is told how the person seems (feeling, mood, energy) before its own reaction.
@Suite struct PersonMoodTests {
    let engine = CompanionEngine(companionName: "Sam")

    @Test func aFrustratedChargedMessageReadsAsSuchInTheGuidanceWithWhatToDo() throws {
        let state = engine.personMessage(text: "This bug is driving me up the wall.", reading: EmotionReading([.annoyance: 0.7, .anger: 0.3]),
                                         personality: .sam, state: engine.initialState(for: .sam), at: engineTestDate).state
        let personMood = try #require(state.personMood)
        #expect(personMood.guidanceLine(companionName: "Sam", personName: "Alex")
            == "- How Alex seems, from their words: sounds frustrated; their mood over this conversation has been low, and their energy seems high.")
        let guidance = ReplyGuidance(personMood: personMood).text(companionName: "Sam", personName: "Alex")
        #expect(guidance.contains("their life.\n\n- How Alex seems"))
        #expect(guidance.contains("match their energy rather than outpacing it"))
        #expect(!guidance.contains("take the lead with these"), "no notes, no directive about them")
        let note = MomentNote.text(engine: engine, personality: .sam, state: state, personName: "Alex", now: engineTestDate,
                                   timeZone: TimeZone(identifier: "UTC")!, previousMessageAt: nil)
        #expect(!note.contains("How Alex seems"), "it lives in the guidance, not the note")
    }

    @Test func moodCarriesAcrossMessagesWhileTheFeelingIsTheLatest() throws {
        var state = engine.initialState(for: .sam)
        #expect(state.personMood == nil)
        state = engine.personMessage(text: "Long day.", reading: EmotionReading([.sadness: 0.8, .neutral: 0.2]),
                                     personality: .sam, state: state, at: engineTestDate).state
        state = engine.personMessage(text: "Ha, that's funny.", reading: EmotionReading([.amusement: 0.4, .neutral: 0.6]),
                                     personality: .sam, state: state, at: engineTestDate).state
        let personMood = try #require(state.personMood)
        #expect(personMood.latestFeeling == .amusement)
        #expect(personMood.pleasure < PersonMood.moodThreshold, "one light line doesn't undo a sad start")
        #expect(personMood.guidanceLine(companionName: "Sam", personName: "Alex").contains("sounds amused"))
    }

    @Test func aPlainMessageIsMatterOfFact() throws {
        let state = engine.personMessage(text: "Move my 3pm to tomorrow.", reading: EmotionReading([.neutral: 0.95]),
                                         personality: .sam, state: engine.initialState(for: .sam), at: engineTestDate).state
        #expect(try #require(state.personMood).guidanceLine(companionName: "Sam", personName: nil).contains("sounds matter-of-fact"))
    }
}
