import Foundation
import NaturalLanguage

/// The fallback reading, always available and instant: Apple's built-in sentiment score, turned
/// into a few GoEmotions. Rough (it hears only "good" or "bad", not which kind), so it is used when
/// the on-device model is unavailable or too slow, and for the companion's own replies.
public struct SentimentEmotionReader: EmotionReader {
    /// How far from neutral the sentiment must be before it counts as a feeling at all.
    static let feltSentiment = 0.25

    public init() {}

    public func read(_ text: String) async -> EmotionReading? { Self.reading(of: text) }

    public static func reading(of text: String) -> EmotionReading {
        let tagger = NLTagger(tagSchemes: [.sentimentScore])
        tagger.string = text
        let (tag, _) = tagger.tag(at: text.startIndex, unit: .paragraph, scheme: .sentimentScore)
        let sentiment = Double(tag?.rawValue ?? "0") ?? 0
        if sentiment >= feltSentiment {
            return EmotionReading([.joy: sentiment * 0.7, .approval: sentiment * 0.4, .neutral: 1 - sentiment])
        }
        if sentiment <= -feltSentiment {
            return EmotionReading([.sadness: -sentiment * 0.6, .annoyance: -sentiment * 0.4, .neutral: 1 + sentiment])
        }
        return EmotionReading([.neutral: 0.8])
    }
}

/// The best reading available within a moment: the on-device model when it answers in time,
/// otherwise the instant sentiment fallback. A reply is never held up waiting for a reading.
public enum EmotionReadingRace {
    /// Fewer words than this and only an unmistakable feeling counts: Apple's model misreads a greeting
    /// ("hey sam" as strong disappointment, "Good morning!" as strong admiration), while a short insult
    /// or a "yay!!" is read right.
    public static let shortMessageWords = 4
    public static let unmistakableInFewWords: Set<GoEmotion> = [.anger, .disgust, .annoyance, .joy, .excitement, .amusement, .gratitude, .love]
    /// A strong reading, as the on-device model scores "strong".
    public static let strongScore = 0.8

    /// What the engine takes from a reading (the owner, 18 December 2026: they were read as sad on every
    /// first message). The sentiment fallback hears greetings and questions as negative ("hey sam" −0.6,
    /// "how are you today?" −0.4), which it turned into sadness: when the model didn't answer, nothing is
    /// guessed and the message counts as neutral. In a short message only a strong, unmistakable feeling counts.
    public static func forEngine(_ reading: EmotionReading, fromModel: Bool, message: String) -> EmotionReading {
        guard fromModel else { return EmotionReading([.neutral: 1]) }
        let words = message.split(whereSeparator: \.isWhitespace).count
        guard words < shortMessageWords else { return reading }
        let kept = reading.scores.filter { emotion, score in unmistakableInFewWords.contains(emotion) && score >= strongScore }
        return kept.isEmpty ? EmotionReading([.neutral: 1]) : EmotionReading(kept)
    }

    /// How long the model may take before the fallback is used for this message. Three seconds (the
    /// owner, 18 December 2026: at 1.2 the model, which takes about that long, nearly always lost to the
    /// fallback, which hears an insult as mild sadness). The reply waits this long for its guidance anyway.
    public static let deadline: Duration = .milliseconds(3000)

    public static func read(_ text: String, preferred: (any EmotionReader)?, deadline: Duration = deadline) async -> EmotionReading {
        await readTellingSource(text, preferred: preferred, deadline: deadline).reading
    }

    /// The same, and whether the reading is the model's (false: the rough sentiment fallback,
    /// which hears only good or bad and is never passed on as how the person feels).
    public static func readTellingSource(_ text: String, preferred: (any EmotionReader)?,
                                         deadline: Duration = deadline) async -> (reading: EmotionReading, fromModel: Bool) {
        guard let preferred else { return (SentimentEmotionReader.reading(of: text), false) }
        let preferredReading = await withTaskGroup(of: EmotionReading?.self) { group in
            group.addTask { await preferred.read(text) }
            group.addTask {
                try? await Task.sleep(for: deadline)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        return preferredReading.map { ($0, true) } ?? (SentimentEmotionReader.reading(of: text), false)
    }
}
