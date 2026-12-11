import Foundation

/// The 28 GoEmotions labels an emotion model scores a message with.
public enum GoEmotion: String, CaseIterable, Codable, Sendable, CodingKeyRepresentable {
    case admiration, amusement, anger, annoyance, approval, caring, confusion, curiosity, desire
    case disappointment, disapproval, disgust, embarrassment, excitement, fear, gratitude, grief
    case joy, love, nervousness, optimism, pride, realization, relief, remorse, sadness, surprise
    case neutral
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
