import Foundation

// Character development, ported from Oread story/traitDrift.js. When an experience repeats
// across recent events (rejection after rejection, kindness after kindness), the related traits
// move a small step. Strong traits resist change:
//   trait += stepSize · patternStrength · direction / (1 + |trait|)
// Switched off for Sam (CompanionEngine.traitDriftIsOn): the owner chooses Sam's personality,
// and whether it should ever move on its own is still an open question.

/// An experience that repeated often enough in recent events to move traits.
public struct DriftPattern: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case social(SocialMeaning)
        case repeatedThreat
        case repeatedSafety
    }

    public let kind: Kind
    public let repeats: Int
    /// repeats ÷ the window of recent events.
    public let strength: Double
    public let effects: [EngineTuning.DriftEffect]

    public static func == (first: DriftPattern, second: DriftPattern) -> Bool {
        first.kind == second.kind && first.repeats == second.repeats && first.strength == second.strength
    }
}

/// One event's worth of drift: the moved values and how far each trait moved.
public struct DriftResult: Sendable, Equatable {
    public let values: [PersonalityAxis: Double]
    public let changes: [PersonalityAxis: Double]
}

extension EngineTuning {
    /// The patterns present in the most recent events of the ledger.
    public func driftPatterns(in ledger: [LedgerEntry]) -> [DriftPattern] {
        let drift = traitDrift
        let recentEvents = ledger.suffix(drift.recentEventWindow)
        let window = Double(drift.recentEventWindow)
        var patterns: [DriftPattern] = []

        for social in drift.socialEffects {
            let repeats = recentEvents.count { $0.appraisal.socialMeaning == social.meaning }
            if repeats >= drift.minimumRepeats {
                patterns.append(DriftPattern(kind: .social(social.meaning), repeats: repeats,
                                             strength: Double(repeats) / window, effects: social.effects))
            }
        }
        let threatRepeats = recentEvents.count { $0.appraisal.threat >= drift.highThreat }
        if threatRepeats >= drift.minimumRepeats {
            patterns.append(DriftPattern(kind: .repeatedThreat, repeats: threatRepeats,
                                         strength: Double(threatRepeats) / window, effects: drift.threatEffects))
        }
        let safetyRepeats = recentEvents.count { $0.appraisal.safety >= drift.highSafety }
        if safetyRepeats >= drift.minimumRepeats {
            patterns.append(DriftPattern(kind: .repeatedSafety, repeats: safetyRepeats,
                                         strength: Double(safetyRepeats) / window, effects: drift.safetyEffects))
        }
        return patterns
    }

    /// Applies one event's worth of drift.
    public func drifting(_ values: [PersonalityAxis: Double], by patterns: [DriftPattern]) -> DriftResult {
        var nextValues = values
        var changes: [PersonalityAxis: Double] = [:]
        for pattern in patterns {
            for effect in pattern.effects {
                guard let current = nextValues[effect.axis] else { continue }
                let resistance = 1 + abs(current)
                let step = traitDrift.stepSize * pattern.strength * effect.direction / resistance
                nextValues[effect.axis] = roundedTo(3, TraitDial.clamped(current + step))
                changes[effect.axis] = roundedTo(3, (changes[effect.axis] ?? 0) + step)
            }
        }
        return DriftResult(values: nextValues, changes: changes)
    }
}
