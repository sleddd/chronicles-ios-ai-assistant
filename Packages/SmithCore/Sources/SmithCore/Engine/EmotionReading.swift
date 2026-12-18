import Foundation

/// The 28 GoEmotions labels an emotion model scores a message with.
public enum GoEmotion: String, CaseIterable, Codable, Sendable, CodingKeyRepresentable {
    case admiration, amusement, anger, annoyance, approval, caring, confusion, curiosity, desire
    case disappointment, disapproval, disgust, embarrassment, excitement, fear, gratitude, grief
    case joy, love, nervousness, optimism, pride, realization, relief, remorse, sadness, surprise
    case neutral

    /// The label for a word an emotion model gave, a label itself or its everyday name: Apple's
    /// on-device model often answers in its own words ("hope", "anxiety", "loss") even when given
    /// the list, and a word left unread was a feeling lost (the owner, 18 December 2026: asking for
    /// something to hope for read as neutral, its "hope, strong" dropped). Nil for a word with no label.
    public static func from(word: String) -> GoEmotion? {
        let cleaned = word.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted)
        return GoEmotion(rawValue: cleaned) ?? everydayWords[cleaned]
    }

    static let everydayWords: [String: GoEmotion] = [
        "hope": .optimism, "hopeful": .optimism, "hopefulness": .optimism, "anticipation": .optimism, "optimistic": .optimism,
        "longing": .desire, "yearning": .desire, "wanting": .desire, "eager": .desire, "eagerness": .desire, "wish": .desire,
        "anxiety": .nervousness, "anxious": .nervousness, "worry": .nervousness, "worried": .nervousness, "stress": .nervousness,
        "stressed": .nervousness, "nervous": .nervousness, "overwhelm": .nervousness, "overwhelmed": .nervousness, "unease": .nervousness,
        "frustration": .annoyance, "frustrated": .annoyance, "irritation": .annoyance, "irritated": .annoyance, "annoyed": .annoyance,
        "loss": .grief, "mourning": .grief, "heartbreak": .grief, "grieving": .grief,
        "loneliness": .sadness, "lonely": .sadness, "hopelessness": .sadness, "despair": .sadness, "sorrow": .sadness,
        "melancholy": .sadness, "sad": .sadness, "unhappiness": .sadness, "tiredness": .sadness, "exhaustion": .sadness, "weariness": .sadness,
        "happiness": .joy, "happy": .joy, "contentment": .joy, "content": .joy, "delight": .joy, "glad": .joy,
        "affection": .love, "tenderness": .love, "warmth": .love,
        "interest": .curiosity, "intrigue": .curiosity, "curious": .curiosity,
        "contempt": .disgust, "revulsion": .disgust, "disgusted": .disgust,
        "shame": .embarrassment, "humiliation": .embarrassment, "embarrassed": .embarrassment,
        "guilt": .remorse, "regret": .remorse, "sorry": .remorse,
        "thankful": .gratitude, "thankfulness": .gratitude, "grateful": .gratitude, "appreciation": .gratitude,
        "confidence": .pride, "confident": .pride, "proud": .pride,
        "amused": .amusement, "humor": .amusement, "humour": .amusement,
        "excited": .excitement, "enthusiasm": .excitement, "thrill": .excitement,
        "scared": .fear, "terror": .fear, "panic": .fear, "afraid": .fear, "dread": .fear,
        "angry": .anger, "rage": .anger, "fury": .anger, "resentment": .anger,
        "disappointed": .disappointment, "letdown": .disappointment,
        "surprised": .surprise, "shock": .surprise, "astonishment": .surprise,
        "relieved": .relief, "confused": .confusion, "admiring": .admiration, "caring": .caring, "concern": .caring,
        "compassion": .caring, "sympathy": .caring, "approving": .approval, "realizing": .realization, "insight": .realization,
    ]
}

/// What an emotion model heard in one message: a score from 0 to 1 per label. Labels left out
/// count as 0.
public struct EmotionReading: Codable, Sendable, Equatable {
    public let scores: [GoEmotion: Double]

    public init(_ scores: [GoEmotion: Double]) {
        self.scores = scores.mapValues { score in score.isFinite ? clampedBetween(score, 0, 1) : 0 }
    }

    public subscript(emotion: GoEmotion) -> Double {
        scores[emotion] ?? 0
    }
}

/// Reads the emotions in a message. A real on-device model comes later; nil means the reading
/// failed, and the caller decides what a skipped event means.
public protocol EmotionReader: Sendable {
    func read(_ text: String) async -> EmotionReading?
}

/// What the person seems to want from the conversation right now.
public enum ConversationalIntent: String, CaseIterable, Codable, Sendable, CodingKeyRepresentable {
    case wantsEmpathy = "wants empathy"
    case wantsPracticalAdvice = "wants practical advice"
    case isJustVenting = "is just venting"
    case hasResolvedThisAndIsMovingOn = "has resolved this and is moving on"
}

/// Zero-shot intent scores, each independent from 0 to 1 (several can be high at once). Data
/// only for now: intents do not move the mood.
public struct IntentReading: Codable, Sendable, Equatable {
    public let scores: [ConversationalIntent: Double]

    public init(_ scores: [ConversationalIntent: Double]) {
        self.scores = scores.mapValues { score in score.isFinite ? clampedBetween(score, 0, 1) : 0 }
    }

    public subscript(intent: ConversationalIntent) -> Double {
        scores[intent] ?? 0
    }
}

/// Reads conversational intent in a message; nil when the reading failed.
public protocol IntentReader: Sendable {
    func read(_ text: String) async -> IntentReading?
}
