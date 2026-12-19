import Foundation

/// How the person seems: their feeling in their latest message, and their mood and energy over
/// the conversation, from the same on-device reading of their words that moves the companion.
/// It goes in the guidance for the reply, with what to do with it.
/// Read from words alone, so it is always said as how they seem, never as fact.
public struct PersonMood: Codable, Sendable, Equatable {
    /// Their mood and energy over the conversation: −1…1 each, smoothed message to message.
    public var pleasure: Double
    public var arousal: Double
    /// Their feeling in the latest message ("frustrated", "excited"); nil when it read as plain.
    public var latestFeeling: GoEmotion?

    public init(pleasure: Double, arousal: Double, latestFeeling: GoEmotion?) {
        self.pleasure = pleasure
        self.arousal = arousal
        self.latestFeeling = latestFeeling
    }

    // MARK: Tuning

    /// How much each new message moves the running mood (the rest is what came before).
    static let newMessageShare = 0.5
    /// The least an emotion must score, neutral discounted, to name their feeling: a clear one or a
    /// strong one, never one only slightly there (a slight reading is too often wrong to pass on).
    static let namedFeelingMinimum = 0.45
    /// Mood: at or above, "good"; at or below the negative, "low".
    static let moodThreshold = 0.25
    /// Energy: at or above, "high"; at or below the negative low mark, "low".
    static let highEnergy = 0.3
    static let lowEnergy = -0.2

    /// How pleasant each emotion is to feel, −1…1.
    static let pleasantness: [GoEmotion: Double] = [
        .admiration: 0.6, .amusement: 0.7, .approval: 0.5, .caring: 0.5, .curiosity: 0.3, .desire: 0.4,
        .excitement: 0.8, .gratitude: 0.8, .joy: 0.9, .love: 0.8, .optimism: 0.7, .pride: 0.7, .relief: 0.6,
        .realization: 0.1, .surprise: 0.1,
        .anger: -0.8, .annoyance: -0.6, .confusion: -0.3, .disappointment: -0.7, .disapproval: -0.5, .disgust: -0.7,
        .embarrassment: -0.5, .fear: -0.8, .grief: -0.9, .nervousness: -0.6, .remorse: -0.6, .sadness: -0.8,
    ]
    /// How much energy each emotion carries, −1 (spent) … 1 (charged).
    static let energy: [GoEmotion: Double] = [
        .admiration: 0.1, .amusement: 0.5, .anger: 0.8, .annoyance: 0.5, .curiosity: 0.3, .desire: 0.5,
        .disgust: 0.4, .embarrassment: 0.3, .excitement: 0.9, .fear: 0.8, .joy: 0.5, .love: 0.3,
        .nervousness: 0.6, .optimism: 0.2, .pride: 0.3, .surprise: 0.6, .confusion: 0.2, .disapproval: 0.2,
        .caring: -0.2, .disappointment: -0.3, .grief: -0.6, .relief: -0.4, .remorse: -0.3, .sadness: -0.5,
    ]
    /// Their feeling put to words.
    static let feelingWords: [GoEmotion: String] = [
        .admiration: "admiring", .amusement: "amused", .anger: "angry", .annoyance: "frustrated", .approval: "pleased",
        .caring: "caring", .confusion: "confused", .curiosity: "curious", .desire: "eager", .disappointment: "disappointed",
        .disapproval: "unhappy about something", .disgust: "put off", .embarrassment: "embarrassed", .excitement: "excited",
        .fear: "afraid", .gratitude: "grateful", .grief: "grieving", .joy: "happy", .love: "affectionate",
        .nervousness: "anxious", .optimism: "hopeful", .pride: "proud", .realization: "thoughtful", .relief: "relieved",
        .remorse: "sorry", .sadness: "sad", .surprise: "surprised",
    ]

    // MARK: Moving it

    /// Their mood after one more message: this message's reading blended into what came before
    /// (the first message sets it).
    /// One message's feelings split into what is pleasant and what is hard, each with its weight
    /// (0…1) and the energy of the pleasant part: mixed feelings ("hope, and sadness") don't cancel.
    static func mixedIn(_ reading: EmotionReading, tuning: EngineTuning) -> (pleasant: Double, hard: Double, pleasantEnergy: Double) {
        var pleasant = 0.0, hard = 0.0, pleasantEnergy = 0.0
        for (emotion, score) in tuning.discountingNeutral(reading) {
            let pleasantness = Self.pleasantness[emotion] ?? 0
            if pleasantness > 0 { pleasant += score * pleasantness; pleasantEnergy += score * (energy[emotion] ?? 0) }
            if pleasantness < 0 { hard -= score * pleasantness }
        }
        return (min(1, pleasant), min(1, hard), clampedBetween(pleasantEnergy, -1, 1))
    }

    /// One message's pleasantness and energy (−1…1 each), from its reading.
    static func feltIn(_ reading: EmotionReading, tuning: EngineTuning) -> (pleasure: Double, energy: Double) {
        var messagePleasure = 0.0, messageEnergy = 0.0
        for (emotion, score) in tuning.discountingNeutral(reading) {
            messagePleasure += score * (pleasantness[emotion] ?? 0)
            messageEnergy += score * (energy[emotion] ?? 0)
        }
        return (clampedBetween(messagePleasure, -1, 1), clampedBetween(messageEnergy, -1, 1))
    }

    public static func after(_ reading: EmotionReading, previous: PersonMood?, tuning: EngineTuning) -> PersonMood {
        let emotional = tuning.discountingNeutral(reading)
        let (messagePleasure, messageEnergy) = feltIn(reading, tuning: tuning)
        let strongest = emotional.filter { entry in entry.value >= namedFeelingMinimum && feelingWords[entry.key] != nil }
            .max { first, second in first.value < second.value }?.key
        guard let previous else {
            return PersonMood(pleasure: roundedTo(2, messagePleasure), arousal: roundedTo(2, messageEnergy), latestFeeling: strongest)
        }
        let keep = 1 - newMessageShare
        return PersonMood(pleasure: roundedTo(2, previous.pleasure * keep + messagePleasure * newMessageShare),
                          arousal: roundedTo(2, previous.arousal * keep + messageEnergy * newMessageShare),
                          latestFeeling: strongest)
    }

    /// Feelings that mean they're down in this message.
    static let downFeelings: Set<GoEmotion> = [.sadness, .grief, .disappointment, .remorse, .nervousness, .fear, .anger,
                                               .annoyance, .embarrassment, .disapproval]

    /// They're down: a low mood over the conversation, or a down feeling clearly in this message.
    public var isDown: Bool {
        pleasure <= -Self.moodThreshold || latestFeeling.map { Self.downFeelings.contains($0) } == true
    }

    // MARK: Saying it

    var feelingWord: String { latestFeeling.flatMap { emotion in Self.feelingWords[emotion] } ?? EngineTexts.personPlainFeeling }
    var moodWord: String {
        pleasure >= Self.moodThreshold ? EngineTexts.personMoodGood : pleasure <= -Self.moodThreshold ? EngineTexts.personMoodLow : EngineTexts.personMoodEven
    }
    var energyWord: String {
        arousal >= Self.highEnergy ? EngineTexts.personEnergyHigh : arousal <= Self.lowEnergy ? EngineTexts.personEnergyLow : EngineTexts.personEnergySteady
    }

    /// Its line in the guidance for the reply, with the names filled in.
    public func guidanceLine(companionName: String, personName: String?) -> String {
        let lines = EngineTexts.personMoodGuidanceLine
            .replacingOccurrences(of: "{feeling}", with: feelingWord)
            .replacingOccurrences(of: "{mood}", with: moodWord)
            .replacingOccurrences(of: "{energy}", with: energyWord)
        return EngineTexts.filled(lines, companion: companionName, person: EngineTexts.personName(personName))
    }
}
