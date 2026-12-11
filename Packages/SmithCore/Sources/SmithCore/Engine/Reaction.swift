import Foundation

/// How the companion reacts to this moment, worked out by the engine from its personality and
/// its current state, so the conversation model doesn't have to simulate either. The personality
/// is an input here, never text in the prompt: the model gets the result (what Sam feels, how
/// strongly it shows, what it's about, and how it comes across) and keeps its own judgment about
/// what to say. Nothing here tells it to agree, concede, defend or reassure.
public struct CompanionReaction: Equatable, Sendable {
    /// Warmth comes from the companion's disposition toward people and toward this person; a
    /// disagreement or a correction leaves it where it was.
    public enum Warmth: String, Sendable { case warm, even, reserved }
    /// Humor shows only when the companion has some and the moment allows it.
    public enum Playfulness: String, Sendable { case earnest, light, lively }
    public enum Energy: String, Sendable { case quiet, steady, animated }

    /// The feeling's name (the nearest mood prototype).
    public var feeling: String
    /// 0…1: how much of the feeling shows, after the companion's steadiness has damped it.
    public var shownIntensity: Double
    /// What the feeling is about, when the engine knows (the meaning of the person's last message).
    public var basis: String?
    public var warmth: Warmth
    public var playfulness: Playfulness
    public var energy: Energy
    /// A hard moment (their bad news, a wound, strain): humor and flourish are out of place.
    public var momentIsHeavy: Bool
}

public enum ReactionCompiler {
    /// Mood distance from rest that counts as fully stirred (dial units).
    static let fullyStirredDistance = 2.0
    /// A very steady companion shows only this share of what it feels.
    static let steadiestShownShare = 0.5
    /// Below this, a feeling barely shows; above `strongly`, it shows clearly.
    static let barelyShows = 0.2
    static let showsClearly = 0.6
    /// Arousal this far above or below where the companion rests reads as animated or quiet
    /// (relative to rest: a very steady companion rests low, and that is steady, not quiet).
    static let animatedRise = 0.5
    static let quietFall = -0.5
    /// Communion (warmth toward people) from which the companion reads as warm, and below which reserved.
    static let warmCommunion = 1.0
    static let reservedCommunion = -0.5
    /// Pleasure and arousal this far above rest make playfulness lively rather than light.
    static let livelyPleasureRise = 0.3
    static let livelyArousalRise = 0.3
    /// Stress from which the companion isn't in a playful frame.
    static let tooStrainedToPlay = 1.0
    /// How hard the person's last message landed before humor is out of place.
    static let tooHeavyForPlay = -0.3
    static let tooThreateningForPlay = 0.5
    /// The voice tags that mean the companion has a sense of humor at all.
    static let humorTags: Set<String> = ["dry", "banter", "absurd"]

    public static func reaction(engine: CompanionEngine, personality: CompanionPersonality, state: CompanionEngineState) -> CompanionReaction {
        let baseline = engine.lore.baselineMood(for: personality)
        let label = engine.lore.moodLabel(for: state.mood)
        // How far the mood has moved from where it rests, then how much of that shows
        let distanceFromRest = ((state.mood.pleasure - baseline.pleasure) * (state.mood.pleasure - baseline.pleasure)
            + (state.mood.arousal - baseline.arousal) * (state.mood.arousal - baseline.arousal)
            + (state.mood.dominance - baseline.dominance) * (state.mood.dominance - baseline.dominance)).squareRoot()
        let felt = min(1, distanceFromRest / fullyStirredDistance)
        let steadiness = max(0, -personality.value(of: .reactivity)) / TraitDial.maximum
        let shown = felt * (1 - (1 - steadiestShownShare) * steadiness)

        let lastMessage = FeelingReasons.lastPersonMessage(state)?.appraisal
        let basis = lastMessage.flatMap { appraisal in EngineTexts.socialMeaningPhrase(appraisal.socialMeaning) }

        return CompanionReaction(
            feeling: label.label,
            shownIntensity: roundedTo(2, shown),
            basis: basis,
            warmth: warmth(personality: personality, state: state),
            playfulness: playfulness(personality: personality, state: state, baseline: baseline, lastMessage: lastMessage),
            energy: energy(mood: state.mood, baseline: baseline),
            momentIsHeavy: momentIsHeavy(state: state, lastMessage: lastMessage)
        )
    }

    static func warmth(personality: CompanionPersonality, state: CompanionEngineState) -> CompanionReaction.Warmth {
        // A wound (an attack, being turned away) cools how warmth shows; friction doesn't
        if state.hurt != nil { return .even }
        let communion = personality.value(of: .communion)
        if communion >= warmCommunion { return .warm }
        return communion < reservedCommunion ? .reserved : .even
    }

    static func momentIsHeavy(state: CompanionEngineState, lastMessage: Appraisal?) -> Bool {
        if state.hurt != nil || state.stress >= tooStrainedToPlay { return true }
        guard let lastMessage else { return false }
        return lastMessage.goalImpact <= tooHeavyForPlay || lastMessage.threat >= tooThreateningForPlay
    }

    static func energy(mood: Mood, baseline: Mood) -> CompanionReaction.Energy {
        let arousalChange = mood.arousal - baseline.arousal
        if arousalChange >= animatedRise { return .animated }
        return arousalChange <= quietFall ? .quiet : .steady
    }

    static func playfulness(personality: CompanionPersonality, state: CompanionEngineState, baseline: Mood,
                            lastMessage: Appraisal?) -> CompanionReaction.Playfulness {
        guard !humorTags.isDisjoint(with: personality.voiceTags) else { return .earnest }
        if momentIsHeavy(state: state, lastMessage: lastMessage) { return .earnest }
        let livelier = state.mood.pleasure - baseline.pleasure >= livelyPleasureRise
            && state.mood.arousal - baseline.arousal >= livelyArousalRise
        return livelier ? .lively : .light
    }

    /// The reaction for the note with the person's message: what the companion feels and how much
    /// of it shows. How it comes across is the expression (`ExpressionCompiler`).
    public static func text(_ reaction: CompanionReaction, companionName: String) -> String {
        var feelingLine = "\(companionName) feels \(reaction.feeling)"
        if reaction.shownIntensity < barelyShows {
            feelingLine += ", though little of it shows"
        } else if reaction.shownIntensity >= showsClearly {
            feelingLine += ", and it shows"
        }
        // The basis is said in the reasons that follow ("What … just said reached Sam as …")
        return feelingLine + "."
    }
}
