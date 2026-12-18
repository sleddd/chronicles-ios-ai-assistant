import Foundation

/// The engine's tuning, ported number for number from Oread's backend/lore/storyEngine.json.
/// Scales: dials −2…2; appraisal fields −1…1 (goal impact, control) or 0…1.
public struct EngineTuning: Sendable {
    public struct NeutralDiscount: Sendable {
        public var neutralEmotion: GoEmotion
        public var maximumNeutralShare: Double
    }

    /// Weights over emotions for each appraisal field.
    public struct AppraisalWeights: Sendable {
        public var goalImpact: [GoEmotion: Double]
        public var novelty: [GoEmotion: Double]
        public var control: [GoEmotion: Double]
        public var threat: [GoEmotion: Double]
        public var safety: [GoEmotion: Double]
    }

    public struct SocialMeaningWeights: Sendable {
        public var meaning: SocialMeaning
        public var weights: [GoEmotion: Double]
    }

    /// How appraisal fields push each mood axis.
    public struct MoodImpulseWeights: Sendable {
        public var pleasurePerGoalImpact: Double
        public var arousalPerNovelty: Double
        public var arousalPerThreat: Double
        public var arousalPerSafety: Double
        public var dominancePerControl: Double
    }

    public struct LingeringHurtTuning: Sendable {
        /// How far pleasure must sit below the resting mood to count as a hurt.
        public var margin: Double
        /// The share of the usual settling a hurt keeps when nothing relieves it.
        public var hold: Double
    }

    public struct MoodDynamicsTuning: Sendable {
        public var gainBase: Double
        public var gainPerStability: Double
        public var decayBase: Double
        public var decayPerStability: Double
        /// Nil turns lingering hurt off, so moods fade as they always did.
        public var lingering: LingeringHurtTuning?
    }

    public struct StressTuning: Sendable {
        public var retention: Double
        public var perThreat: Double
        public var perSafety: Double
        public var maximum: Double
    }

    public struct PlasticityShiftTuning: Sendable {
        public var perSafety: Double
        public var perThreat: Double
    }

    public struct DriftEffect: Sendable {
        public var axis: PersonalityAxis
        public var direction: Double
    }

    public struct SocialDriftEffects: Sendable {
        public var meaning: SocialMeaning
        public var effects: [DriftEffect]
    }

    public struct TraitDriftTuning: Sendable {
        public var recentEventWindow: Int
        public var minimumRepeats: Int
        public var stepSize: Double
        public var highThreat: Double
        public var highSafety: Double
        public var socialEffects: [SocialDriftEffects]
        public var threatEffects: [DriftEffect]
        public var safetyEffects: [DriftEffect]
    }

    public struct PushedAwayTuning: Sendable {
        public var baseHurt: Double
        public var hurtPerCare: Double
        public var threatPerCare: Double
        public var controlLoss: Double
    }

    public struct StruckTuning: Sendable {
        public var hurt: Double
        public var threat: Double
        public var controlPerAgency: Double
    }

    public struct ApologyTuning: Sendable {
        public var minimumRemorse: Double
        /// The remorse an apology's own words carry, when the emotion model heard less (it
        /// often hears "I'm sorry" as sadness).
        public var remorseInTheWords: Double
        public var ease: Double
        public var safety: Double
    }

    public struct EmpathyTuning: Sendable {
        public var baseline: Double
        public var regardWeight: Double
        public var dialWeights: [AxisWeight]
        public var concernShare: Double
        public var trustSafety: Double
        public var closenessThreshold: Double
        public var pushedAway: PushedAwayTuning
        public var struck: StruckTuning
        public var apology: ApologyTuning
    }

    public var neutralDiscount: NeutralDiscount
    public var appraisalWeights: AppraisalWeights
    /// In Oread's order: on a tie the first meaning wins.
    public var socialMeanings: [SocialMeaningWeights]
    public var socialThreshold: Double
    public var strongestEmotionCount: Int
    public var moodImpulse: MoodImpulseWeights
    public var moodDynamics: MoodDynamicsTuning
    public var stress: StressTuning
    public var plasticityShift: PlasticityShiftTuning
    public var traitDrift: TraitDriftTuning
    public var empathy: EmpathyTuning
    public var ledgerLimit: Int

    /// Oread's storyEngine.json.
    public static let oread = EngineTuning(
        neutralDiscount: NeutralDiscount(neutralEmotion: .neutral, maximumNeutralShare: 0.6),
        appraisalWeights: AppraisalWeights(
            goalImpact: [
                .joy: 1, .gratitude: 1, .love: 1, .excitement: 0.8, .optimism: 0.8, .relief: 0.8,
                .caring: 0.8, .admiration: 0.8, .approval: 0.6, .pride: 0.6, .amusement: 0.6,
                .sadness: -1, .grief: -1, .anger: -1, .disgust: -1, .fear: -1, .disappointment: -0.8,
                .disapproval: -0.8, .annoyance: -0.6, .nervousness: -0.6, .embarrassment: -0.5, .remorse: -0.5,
            ],
            novelty: [.surprise: 1, .realization: 0.6, .confusion: 0.6, .curiosity: 0.5, .excitement: 0.4],
            control: [
                .pride: 0.6, .approval: 0.5, .optimism: 0.5, .gratitude: 0.3, .joy: 0.3,
                .fear: -1, .nervousness: -0.8, .grief: -0.6, .confusion: -0.5, .embarrassment: -0.5,
                .sadness: -0.4, .anger: -0.4,
            ],
            threat: [.fear: 1, .anger: 1, .disgust: 0.7, .nervousness: 0.6, .annoyance: 0.5, .disapproval: 0.3],
            safety: [.caring: 1, .love: 1, .gratitude: 0.8, .relief: 0.8, .approval: 0.5, .joy: 0.4]
        ),
        socialMeanings: [
            SocialMeaningWeights(meaning: .acceptance, weights: [.approval: 1]),
            SocialMeaningWeights(meaning: .rejection, weights: [.disapproval: 0.6, .disappointment: 0.6, .annoyance: 0.4]),
            SocialMeaningWeights(meaning: .kindness, weights: [.caring: 1, .gratitude: 1]),
            SocialMeaningWeights(meaning: .hostility, weights: [.anger: 1, .disgust: 1]),
            SocialMeaningWeights(meaning: .praise, weights: [.admiration: 1, .pride: 0.5]),
            SocialMeaningWeights(meaning: .criticism, weights: [.disapproval: 1, .annoyance: 0.5]),
            SocialMeaningWeights(meaning: .intimacy, weights: [.love: 1, .desire: 0.6]),
            SocialMeaningWeights(meaning: .conflict, weights: [.annoyance: 0.6, .disapproval: 0.4, .anger: 0.4]),
            // No "being left": they come and go as they like, and their own sadness or grief is theirs,
            // never something done to the companion (the owner's decision, 16 December 2026)
        ],
        socialThreshold: 0.25,
        strongestEmotionCount: 3,
        moodImpulse: MoodImpulseWeights(
            pleasurePerGoalImpact: 1.5,
            arousalPerNovelty: 0.6,
            arousalPerThreat: 0.8,
            arousalPerSafety: -0.4,
            dominancePerControl: 1.0
        ),
        moodDynamics: MoodDynamicsTuning(
            gainBase: 1.5,
            gainPerStability: -0.5,
            decayBase: 0.4,
            decayPerStability: 0.2,
            lingering: LingeringHurtTuning(margin: 0.4, hold: 0.2)
        ),
        stress: StressTuning(retention: 0.7, perThreat: 0.6, perSafety: 0.5, maximum: 2),
        plasticityShift: PlasticityShiftTuning(perSafety: 1.0, perThreat: -1.0),
        traitDrift: TraitDriftTuning(
            recentEventWindow: 6,
            minimumRepeats: 2,
            stepSize: 0.02,
            highThreat: 0.5,
            highSafety: 0.5,
            socialEffects: [
                SocialDriftEffects(meaning: .acceptance, effects: [
                    DriftEffect(axis: .attachmentAnxiety, direction: -1), DriftEffect(axis: .valence, direction: 0.5),
                ]),
                SocialDriftEffects(meaning: .rejection, effects: [
                    DriftEffect(axis: .attachmentAnxiety, direction: 1), DriftEffect(axis: .communion, direction: -0.5),
                ]),
                SocialDriftEffects(meaning: .kindness, effects: [
                    DriftEffect(axis: .communion, direction: 1), DriftEffect(axis: .attachmentAvoidance, direction: -0.5),
                ]),
                SocialDriftEffects(meaning: .hostility, effects: [
                    DriftEffect(axis: .valence, direction: -1), DriftEffect(axis: .reactivity, direction: 1),
                ]),
                SocialDriftEffects(meaning: .praise, effects: [
                    DriftEffect(axis: .valence, direction: 1), DriftEffect(axis: .agency, direction: 0.5),
                ]),
                SocialDriftEffects(meaning: .criticism, effects: [
                    DriftEffect(axis: .valence, direction: -0.5), DriftEffect(axis: .attachmentAnxiety, direction: 0.5),
                ]),
                SocialDriftEffects(meaning: .intimacy, effects: [
                    DriftEffect(axis: .attachmentAvoidance, direction: -1), DriftEffect(axis: .communion, direction: 0.5),
                ]),
                SocialDriftEffects(meaning: .conflict, effects: [
                    DriftEffect(axis: .agency, direction: 0.5), DriftEffect(axis: .reactivity, direction: 0.5),
                ]),
                SocialDriftEffects(meaning: .abandonment, effects: [
                    DriftEffect(axis: .attachmentAnxiety, direction: 1), DriftEffect(axis: .attachmentAvoidance, direction: 0.5),
                ]),
            ],
            threatEffects: [DriftEffect(axis: .reactivity, direction: 0.5), DriftEffect(axis: .valence, direction: -0.5)],
            safetyEffects: [DriftEffect(axis: .reactivity, direction: -0.5), DriftEffect(axis: .valence, direction: 0.5)]
        ),
        empathy: EmpathyTuning(
            baseline: 0.4,
            regardWeight: 0.25,
            dialWeights: [
                AxisWeight(axis: .communion, weight: 0.1),
                AxisWeight(axis: .reactivity, weight: -0.08),
                AxisWeight(axis: .attachmentAvoidance, weight: -0.05),
            ],
            concernShare: 0.3,
            trustSafety: 0.3,
            closenessThreshold: 0.6,
            pushedAway: PushedAwayTuning(baseHurt: 0.3, hurtPerCare: 0.5, threatPerCare: 0.3, controlLoss: 0.3),
            struck: StruckTuning(hurt: 0.7, threat: 0.7, controlPerAgency: 0.3),
            apology: ApologyTuning(minimumRemorse: 0.4, remorseInTheWords: 0.7, ease: 0.4, safety: 0.6)
        ),
        ledgerLimit: 60
    )
}
