import Foundation

/// How much a situational rule moves a trait, and the word the prompt uses for it.
public enum SituationalShift: String, Codable, Sendable, CaseIterable {
    case slight
    case strong

    public var word: String {
        switch self {
        case .slight: "somewhat"
        case .strong: "noticeably"
        }
    }
}

/// Which way a situational rule moves a trait: toward its low or its high pole.
public enum ShiftDirection: String, Codable, Sendable {
    case low
    case high
}

/// "When the person is upset, you become somewhat more warm." Situation ids come from the
/// lorebook; a rule the lorebook doesn't know is skipped, as in Oread.
public struct SituationalRule: Codable, Sendable, Equatable {
    public var situation: String
    public var axis: PersonalityAxis
    public var direction: ShiftDirection
    public var amount: SituationalShift

    public init(situation: String, axis: PersonalityAxis, direction: ShiftDirection, amount: SituationalShift) {
        self.situation = situation
        self.axis = axis
        self.direction = direction
        self.amount = amount
    }
}

/// The companion's personality: the nine trait dials, voice tags and situational rules. It is
/// data the owner chooses, never code. Honesty-humility is not a choice: Sam holds a fixed
/// standard of sincerity, so it is pinned whatever is stored or set.
public struct CompanionPersonality: Codable, Sendable, Equatable {
    /// Sam's sincerity standard (the "very high" band: sincere, owns mistakes, never flatters).
    public static let honestyHumilityStandard = 2.0

    /// Sam as the owner chose (2026-12-11): warm, intellectually adventurous, emotionally steady,
    /// independent-minded, optimistic without relentless cheer, close without dependency.
    public static let sam = CompanionPersonality(
        traitValues: [
            .valence: 1, .reactivity: -2, .agency: 1, .communion: 2, .conscientiousness: 1,
            .openness: 2, .attachmentAnxiety: -2, .attachmentAvoidance: -1,
        ],
        // Several per group where the owner chose several (humor, curiosity, values); pacing has
        // none, since it follows the moment
        voiceTags: ["dry", "banter", "absurd", "conversational", "connector", "tester", "candor", "kindness", "independence"]
    )

    /// The base every companion starts from (2026-12-12): Sam's dials and manner, and no interests
    /// of its own given to it. Those it forms in conversation, in its memory.
    public static let base = sam

    /// Every adjustable dial in the middle band, no tags: a reference point for testing the
    /// engine's mechanics apart from any one personality.
    public static let neutral = CompanionPersonality(traitValues: [:])

    /// Sam's personality.
    public static let `default` = sam

    public private(set) var traitValues: [PersonalityAxis: Double]
    /// Tag ids from the lorebook's voice tags.
    public var voiceTags: [String]
    public var situationalRules: [SituationalRule]
    /// Sam's own interests: what Sam brings to a conversation, never borrowed from the person's.
    public var interests: [String]

    /// Missing axes sit at 0; values are clamped to the dial; honesty-humility is pinned.
    public init(traitValues: [PersonalityAxis: Double], voiceTags: [String] = [], situationalRules: [SituationalRule] = [],
                interests: [String] = []) {
        self.traitValues = Self.normalized(traitValues)
        self.voiceTags = voiceTags
        self.situationalRules = situationalRules
        self.interests = interests
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let storedValues = try container.decodeIfPresent([PersonalityAxis: Double].self, forKey: .traitValues) ?? [:]
        self.init(
            traitValues: storedValues,
            voiceTags: try container.decodeIfPresent([String].self, forKey: .voiceTags) ?? [],
            situationalRules: try container.decodeIfPresent([SituationalRule].self, forKey: .situationalRules) ?? [],
            interests: try container.decodeIfPresent([String].self, forKey: .interests) ?? []
        )
    }

    public func value(of axis: PersonalityAxis) -> Double {
        traitValues[axis] ?? 0
    }

    /// A copy with one dial set. Setting honesty-humility changes nothing.
    public func setting(_ axis: PersonalityAxis, to value: Double) -> CompanionPersonality {
        var changed = traitValues
        changed[axis] = value
        return CompanionPersonality(traitValues: changed, voiceTags: voiceTags, situationalRules: situationalRules, interests: interests)
    }

    func withTraitValues(_ values: [PersonalityAxis: Double]) -> CompanionPersonality {
        CompanionPersonality(traitValues: values, voiceTags: voiceTags, situationalRules: situationalRules, interests: interests)
    }

    private static func normalized(_ values: [PersonalityAxis: Double]) -> [PersonalityAxis: Double] {
        var normalized: [PersonalityAxis: Double] = [:]
        for axis in PersonalityAxis.allCases {
            let stored = values[axis] ?? 0
            normalized[axis] = stored.isFinite ? TraitDial.clamped(stored) : 0
        }
        normalized[.honestyHumility] = honestyHumilityStandard
        return normalized
    }
}

// Master dials (Oread lore/metatraits.js): weighted averages over several trait dials.
extension PersonalityLore {
    func masterDialValue(_ dialLore: MasterDialLore, _ values: [PersonalityAxis: Double]) -> Double {
        var weightedSum = 0.0
        var totalWeight = 0.0
        for axisWeight in dialLore.weights {
            weightedSum += axisWeight.weight * (values[axisWeight.axis] ?? 0)
            totalWeight += abs(axisWeight.weight)
        }
        guard totalWeight > 0 else { return 0 }
        return weightedSum / totalWeight
    }

    /// Both master dials, rounded to two decimals as Oread shows them.
    public func masterDials(for personality: CompanionPersonality) -> [MasterDial: Double] {
        var result: [MasterDial: Double] = [:]
        for dialLore in masterDials {
            result[dialLore.dial] = roundedTo(2, masterDialValue(dialLore, personality.traitValues))
        }
        return result
    }

    /// Moving a master dial shifts each of its traits by the same amount, in the direction of
    /// its weight. Axes in `heldAxes` stay where they are (Sam's honesty standard).
    func movingMasterDial(
        _ dialLore: MasterDialLore,
        values: [PersonalityAxis: Double],
        to target: Double,
        holding heldAxes: Set<PersonalityAxis>
    ) -> [PersonalityAxis: Double] {
        var moved = values
        let distanceToTarget = target - masterDialValue(dialLore, values)
        for axisWeight in dialLore.weights where !heldAxes.contains(axisWeight.axis) {
            guard let current = moved[axisWeight.axis] else { continue }
            let direction: Double = axisWeight.weight < 0 ? -1 : (axisWeight.weight > 0 ? 1 : 0)
            let shifted = current + direction * distanceToTarget
            moved[axisWeight.axis] = TraitDial.clamped(TraitDial.roundedToTenth(shifted))
        }
        return moved
    }
}
