import Foundation

/// What a message means socially to the one it reaches. "repair" is never read from emotions;
/// only an apology to a companion carrying a hurt is taken that way (Empathy.swift).
public enum SocialMeaning: String, CaseIterable, Codable, Sendable {
    case noMeaning = "none"
    case acceptance, rejection, kindness, hostility, praise, criticism, intimacy, conflict, abandonment
    case repair
}

public struct EmotionScore: Codable, Sendable, Equatable {
    public let emotion: GoEmotion
    public let score: Double

    public init(emotion: GoEmotion, score: Double) {
        self.emotion = emotion
        self.score = score
    }
}

/// How an event lands on the companion. It judges the event only; it never sets personality.
/// Ported from Oread story/emotionsToAppraisal.js.
public struct Appraisal: Codable, Sendable, Equatable {
    /// −1…1: helps (+) or hurts (−) what the companion wants.
    public var goalImpact: Double
    /// 0…1: how unexpected it is.
    public var novelty: Double
    /// −1…1: how much say the companion has in what happens.
    public var control: Double
    /// 0…1: danger or harm, physical or emotional.
    public var threat: Double
    /// 0…1: how safe and supported the companion is.
    public var safety: Double
    public var socialMeaning: SocialMeaning
    /// The strongest emotions as the model heard them (neutral included, not discounted).
    public var strongestEmotions: [EmotionScore]
    /// How much the companion felt for the person, when empathy decided how it landed.
    public var empathy: Double?

    public init(
        goalImpact: Double = 0,
        novelty: Double = 0,
        control: Double = 0,
        threat: Double = 0,
        safety: Double = 0,
        socialMeaning: SocialMeaning = .noMeaning,
        strongestEmotions: [EmotionScore] = [],
        empathy: Double? = nil
    ) {
        self.goalImpact = goalImpact
        self.novelty = novelty
        self.control = control
        self.threat = threat
        self.safety = safety
        self.socialMeaning = socialMeaning
        self.strongestEmotions = strongestEmotions
        self.empathy = empathy
    }

    /// Nothing happened that matters.
    public static let calm = Appraisal()
}

extension EngineTuning {
    /// Classifiers often call short lines mostly "neutral", which drowns the emotional signal.
    /// Rescaling the other emotions by the non-neutral share lets that signal count.
    public func discountingNeutral(_ reading: EmotionReading) -> [GoEmotion: Double] {
        let neutralShare = min(reading[neutralDiscount.neutralEmotion], neutralDiscount.maximumNeutralShare)
        let emotionalShare = 1 - neutralShare
        var rescaled: [GoEmotion: Double] = [:]
        for (emotion, score) in reading.scores where emotion != neutralDiscount.neutralEmotion {
            rescaled[emotion] = min(1, score / emotionalShare)
        }
        return rescaled
    }

    /// The reading turned into an appraisal, with Oread's weights.
    public func appraisal(of reading: EmotionReading) -> Appraisal {
        let emotional = discountingNeutral(reading)
        let weights = appraisalWeights
        return Appraisal(
            goalImpact: Self.signedField(weights.goalImpact, emotional),
            novelty: Self.unsignedField(weights.novelty, emotional),
            control: Self.signedField(weights.control, emotional),
            threat: Self.unsignedField(weights.threat, emotional),
            safety: Self.unsignedField(weights.safety, emotional),
            socialMeaning: strongestSocialMeaning(emotional),
            strongestEmotions: strongestEmotions(in: reading, count: strongestEmotionCount)
        )
    }

    /// The highest-scoring emotions, strongest first. Ties keep the label order.
    public func strongestEmotions(in reading: EmotionReading, count: Int) -> [EmotionScore] {
        let ranked = GoEmotion.allCases
            .filter { reading.scores[$0] != nil }
            .enumerated()
            .sorted { first, second in
                let firstScore = reading[first.element]
                let secondScore = reading[second.element]
                if firstScore != secondScore { return firstScore > secondScore }
                return first.offset < second.offset
            }
        return ranked.prefix(count).map { entry in
            EmotionScore(emotion: entry.element, score: roundedTo(2, reading[entry.element]))
        }
    }

    func strongestSocialMeaning(_ emotional: [GoEmotion: Double]) -> SocialMeaning {
        var strongestMeaning = SocialMeaning.noMeaning
        var strongestScore = socialThreshold
        for candidate in socialMeanings {
            let score = Self.weightedSum(candidate.weights, emotional)
            if score > strongestScore {
                strongestScore = score
                strongestMeaning = candidate.meaning
            }
        }
        return strongestMeaning
    }

    static func weightedSum(_ weights: [GoEmotion: Double], _ scores: [GoEmotion: Double]) -> Double {
        var total = 0.0
        for (emotion, weight) in weights {
            total += weight * (scores[emotion] ?? 0)
        }
        return total
    }

    private static func signedField(_ weights: [GoEmotion: Double], _ scores: [GoEmotion: Double]) -> Double {
        roundedTo(2, clampedBetween(weightedSum(weights, scores), -1, 1))
    }

    private static func unsignedField(_ weights: [GoEmotion: Double], _ scores: [GoEmotion: Double]) -> Double {
        roundedTo(2, clampedBetween(weightedSum(weights, scores), 0, 1))
    }
}
