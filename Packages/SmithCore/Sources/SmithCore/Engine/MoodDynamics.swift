import Foundation

// How an event moves the mood, and stress. Ported from Oread story/moodDynamics.js and
// story/stress.js. Each event the mood decays partway back toward the resting mood, then takes
// the event's jolt:
//   mood = baseline + (mood − baseline) · (1 − decay) + impulse · gain
// Labile companions feel events harder (more gain); stable ones settle back faster (more decay).
// A hurt settles only as far as the event relieves it (LingeringHurt.swift), which arrives here
// as `settling`, the share of the usual decay to apply.

extension PersonalityLore {
    /// The mood the companion settles into when nothing is happening, from the lorebook's
    /// resting weights over traits and master dials.
    public func baselineMood(for personality: CompanionPersonality) -> Mood {
        var baseline = Mood.neutral
        for moodAxis in MoodAxis.allCases {
            var total = 0.0
            for restWeight in restingMoodWeights[moodAxis] ?? [] {
                total += restWeight.weight * dialValue(restWeight.source, personality)
            }
            baseline[moodAxis] = roundedTo(2, TraitDial.clamped(total))
        }
        return baseline
    }

    private func dialValue(_ source: DialSource, _ personality: CompanionPersonality) -> Double {
        switch source {
        case .axis(let axis):
            return personality.value(of: axis)
        case .masterDial(let dial):
            guard let dialLore = masterDialLore(dial) else { return 0 }
            return roundedTo(2, masterDialValue(dialLore, personality.traitValues))
        }
    }
}

/// How strongly the mood takes an event, and how fast it settles back.
public struct MoodResponsiveness: Sendable, Equatable {
    public let gain: Double
    public let decay: Double
}

extension EngineTuning {
    /// The event's push on each mood axis, from the impulse weights over appraisal fields.
    public func moodImpulse(_ appraisal: Appraisal) -> Mood {
        let weights = moodImpulse
        let arousal = weights.arousalPerNovelty * appraisal.novelty
            + weights.arousalPerThreat * appraisal.threat
            + weights.arousalPerSafety * appraisal.safety
        return Mood(
            pleasure: roundedTo(2, weights.pleasurePerGoalImpact * appraisal.goalImpact),
            arousal: roundedTo(2, arousal),
            dominance: roundedTo(2, weights.dominancePerControl * appraisal.control)
        )
    }

    /// Gain and decay come from stability, scaled from the dial's −2…2 to −1…1.
    public func moodResponsiveness(stability: Double) -> MoodResponsiveness {
        let scaledStability = TraitDial.clamped(stability) / TraitDial.range
        return MoodResponsiveness(
            gain: moodDynamics.gainBase + moodDynamics.gainPerStability * scaledStability,
            decay: moodDynamics.decayBase + moodDynamics.decayPerStability * scaledStability
        )
    }

    public func updatedMood(_ mood: Mood, baseline: Mood, impulse: Mood, stability: Double, settling: Double = 1) -> Mood {
        let responsiveness = moodResponsiveness(stability: stability)
        let decay = responsiveness.decay * settling
        var nextMood = Mood.neutral
        for moodAxis in MoodAxis.allCases {
            let distanceFromBaseline = mood[moodAxis] - baseline[moodAxis]
            let settled = baseline[moodAxis] + distanceFromBaseline * (1 - decay)
            nextMood[moodAxis] = roundedTo(2, TraitDial.clamped(settled + impulse[moodAxis] * responsiveness.gain))
        }
        return nextMood
    }

    /// Stress (allostatic load) rises with threat, drains with safety and carries over, so a run
    /// of bad events frays the companion and a safe one steadies them.
    public func updatedStress(_ currentStress: Double, appraisal: Appraisal) -> Double {
        let carriedOver = currentStress * stress.retention
        let added = appraisal.threat * stress.perThreat
        let relieved = appraisal.safety * stress.perSafety
        let bounded = max(0, min(stress.maximum, carriedOver + added - relieved))
        return roundedTo(2, bounded)
    }
}
