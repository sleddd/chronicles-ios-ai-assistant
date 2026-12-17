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
    /// Empathy: what the companion feels with the person, when their message was about
    /// themselves (their day, their news) rather than aimed at the companion.
    public var empathy: Empathy? = nil

    public enum Empathy: Equatable, Sendable {
        /// Their hard feeling, felt for them: "feels for Atlas, who sounds frustrated".
        case feelsFor(String)
        /// Their good feeling, shared: "shares in Atlas's excitement".
        case sharesIn(String)
    }
}

public enum ReactionCompiler {
    /// Mood distance from rest that counts as fully stirred (dial units).
    static let fullyStirredDistance = 2.0
    /// A very steady companion shows only this share of what it feels.
    static let steadiestShownShare = 0.9
    /// At least this much of what it feels always shows (the owner's decision, 17 December 2026:
    /// Sam is expressive, never a closed book).
    static let leastShown = 0.35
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
    /// Stress from which the companion isn't in a playful frame. High, so ordinary frustration
    /// carried over a few messages doesn't take humor away (the owner, 17 December 2026: humor was
    /// "not in play" nine times in ten).
    static let tooStrainedToPlay = 1.6
    /// How hard the person's last message landed before humor is out of place: only a truly heavy
    /// moment (grief, real fear), never a frustrated or disappointed one.
    static let tooHeavyForPlay = -0.7
    static let tooThreateningForPlay = 0.75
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
        let shown = max(leastShown, felt * (1 - (1 - steadiestShownShare) * steadiness))

        let lastMessage = FeelingReasons.lastPersonMessage(state)?.appraisal
        let basis = lastMessage.flatMap { appraisal in EngineTexts.socialMeaningPhrase(appraisal.socialMeaning) }

        return CompanionReaction(
            feeling: label.label + label.undertone.map { ", with something \($0) in it" }.orEmpty,
            shownIntensity: roundedTo(2, shown),
            basis: basis,
            warmth: warmth(personality: personality, state: state),
            playfulness: playfulness(personality: personality, state: state, baseline: baseline, lastMessage: lastMessage),
            energy: energy(mood: state.mood, baseline: baseline),
            momentIsHeavy: momentIsHeavy(state: state, lastMessage: lastMessage),
            empathy: lastMessage.flatMap(empathy)
        )
    }

    static func warmth(personality: CompanionPersonality, state: CompanionEngineState) -> CompanionReaction.Warmth {
        // A wound (an attack, being turned away) cools how warmth shows; friction doesn't
        if state.hurt != nil { return .even }
        let communion = personality.value(of: .communion)
        if communion >= warmCommunion { return .warm }
        return communion < reservedCommunion ? .reserved : .even
    }

    /// Their feelings put to words, by the strongest emotion they expressed. Only when the message
    /// was about themselves (the engine's empathy step set how much the companion felt for them);
    /// an emotion aimed at the companion is the companion's own business, not something to share.
    static let feltForWords: [GoEmotion: String] = [
        .sadness: "sad", .grief: "grieving", .disappointment: "disappointed", .annoyance: "frustrated",
        .anger: "angry", .nervousness: "anxious", .fear: "afraid", .embarrassment: "embarrassed",
        .confusion: "confused", .remorse: "sorry", .disgust: "put off", .disapproval: "unhappy about it",
    ]
    static let sharedWords: [GoEmotion: String] = [
        .joy: "happiness", .excitement: "excitement", .pride: "pride", .relief: "relief", .gratitude: "gratitude",
        .amusement: "amusement", .optimism: "hope", .love: "love", .admiration: "admiration", .curiosity: "curiosity",
        .surprise: "surprise",
    ]

    static func empathy(_ lastMessage: Appraisal) -> CompanionReaction.Empathy? {
        guard lastMessage.empathy != nil else { return nil }
        for felt in lastMessage.strongestEmotions where felt.emotion != .neutral {
            if let word = feltForWords[felt.emotion] { return .feelsFor(word) }
            if let word = sharedWords[felt.emotion] { return .sharesIn(word) }
        }
        return nil
    }

    static func momentIsHeavy(state: CompanionEngineState, lastMessage: Appraisal?) -> Bool {
        if state.hurt != nil || state.stress >= tooStrainedToPlay { return true }
        guard let lastMessage else { return false }
        if lastMessage.goalImpact <= tooHeavyForPlay || lastMessage.threat >= tooThreateningForPlay { return true }
        // Grief, fear or deep sadness in what they said: never a moment for jokes. Frustration,
        // annoyance and disappointment are, if humor comes naturally.
        return lastMessage.strongestEmotions.contains { scored in (heavyEmotions[scored.emotion] ?? 2) <= scored.score }
    }

    /// How strongly each emotion must be heard before the moment is too heavy for humor.
    static let heavyEmotions: [GoEmotion: Double] = [.grief: 0.3, .fear: 0.5, .sadness: 0.6, .remorse: 0.6, .nervousness: 0.7]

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
    public static func text(_ reaction: CompanionReaction, companionName: String, personName: String? = nil) -> String {
        var feelingLine = "\(companionName) feels \(reaction.feeling)"
        if reaction.shownIntensity < barelyShows {
            feelingLine += ", though little of it shows"
        } else if reaction.shownIntensity >= showsClearly {
            feelingLine += ", and it shows"
        }
        // Empathy: what it feels with them, by name
        let person = EngineTexts.personName(personName)
        switch reaction.empathy {
        case .feelsFor(let feeling)?:
            feelingLine += EngineTexts.feelsForPhrase.replacingOccurrences(of: "{person}", with: person).replacingOccurrences(of: "{feeling}", with: feeling)
        case .sharesIn(let feeling)?:
            feelingLine += EngineTexts.sharesInPhrase.replacingOccurrences(of: "{person}", with: person).replacingOccurrences(of: "{feeling}", with: feeling)
        case nil:
            break
        }
        // The basis is said in the reasons that follow ("What … just said reached Sam as …")
        return feelingLine + ". " + EngineTexts.energyLine
            .replacingOccurrences(of: "{companion}", with: companionName)
            .replacingOccurrences(of: "{energy}", with: EngineExpression.energyWord(reaction.energy))
    }
}
