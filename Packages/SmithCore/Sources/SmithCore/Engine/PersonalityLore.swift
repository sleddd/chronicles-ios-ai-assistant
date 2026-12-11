import Foundation

// The vocabulary of a personality, ported from Oread's lorebook (lore/dials.js, metatraits.js,
// patterns.js): nine trait axes on a dial from −2 to 2, five bands that pick each axis's text,
// two master dials that average several axes, voice tags, situations and patterns. The texts
// themselves live in CompanionLore.swift; this file holds their shapes.

/// The nine trait axes, in the lorebook's order. Raw values are Oread's ids, so stored data
/// and the lorebook read the same.
public enum PersonalityAxis: String, CaseIterable, Codable, Sendable, CodingKeyRepresentable {
    case valence
    case reactivity
    case agency
    case communion
    case honestyHumility = "honesty_humility"
    case conscientiousness
    case openness
    case attachmentAnxiety = "attach_anxiety"
    case attachmentAvoidance = "attach_avoidance"
}

/// The two master dials (Oread's metatraits).
public enum MasterDial: String, CaseIterable, Codable, Sendable {
    case stability
    case plasticity
}

/// The five bands a dial value falls into; each band has its own text.
public enum TraitBand: String, CaseIterable, Codable, Sendable {
    case veryLow = "very_low"
    case low
    case mid
    case high
    case veryHigh = "very_high"
}

/// Every dial runs from −2 to 2.
public enum TraitDial {
    public static let minimum = -2.0
    public static let maximum = 2.0
    /// Half the span, used to scale a dial to −1…1.
    public static let range = 2.0

    public static func clamped(_ value: Double) -> Double {
        Swift.max(minimum, Swift.min(maximum, value))
    }

    public static func roundedToTenth(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }
}

/// Oread rounds most results to a fixed number of decimals (`toFixed`); this does the same.
func roundedTo(_ decimals: Int, _ value: Double) -> Double {
    let scale = pow(10, Double(decimals))
    return (value * scale).rounded() / scale
}

func clampedBetween(_ value: Double, _ lowest: Double, _ highest: Double) -> Double {
    Swift.max(lowest, Swift.min(highest, value))
}

public struct BandLimit: Sendable {
    public let band: TraitBand
    public let upperLimit: Double
}

public struct AxisWeight: Sendable {
    public let axis: PersonalityAxis
    public let weight: Double
}

public struct MasterDialLore: Sendable {
    public let dial: MasterDial
    public let name: String
    public let lowPole: String
    public let highPole: String
    public let weights: [AxisWeight]
}

/// Two lines that follow an axis's band text: how the trait shows in what the companion
/// notices first, and how it shapes their reactions.
public struct LanguageLines: Sendable {
    public let description: String
    public let reaction: String
}

public struct AxisLore: Sendable {
    public let axis: PersonalityAxis
    public let group: String
    public let name: String
    public let lowPole: String
    public let highPole: String
    public let textByBand: [TraitBand: String]
    /// The middle band has no language lines.
    public let languageByBand: [TraitBand: LanguageLines]
}

public struct VoiceTag: Sendable {
    public let id: String
    public let label: String
    public let text: String
}

public struct VoiceTagGroup: Sendable {
    public let name: String
    public let tags: [VoiceTag]
}

public struct Situation: Sendable {
    public let id: String
    public let text: String
}

/// A note that applies when several dials sit in given ranges. Patterns go into the prompt;
/// warnings are for whoever sets the dials.
public struct TraitPattern: Sendable {
    public enum Kind: String, Sendable {
        case pattern
        case warning
    }

    public let conditions: [PersonalityAxis: ClosedRange<Double>]
    public let kind: Kind
    public let text: String

    func matches(_ personality: CompanionPersonality) -> Bool {
        conditions.allSatisfy { axis, range in range.contains(personality.value(of: axis)) }
    }
}

public struct MoodPrototype: Sendable {
    public let label: String
    public let pleasure: Double
    public let arousal: Double
    public let dominance: Double
    /// What this mood is like from inside; empty for neutral.
    public let show: String
}

/// What a resting-mood weight reads: a trait axis or a master dial.
public enum DialSource: Sendable {
    case axis(PersonalityAxis)
    case masterDial(MasterDial)
}

public struct RestWeight: Sendable {
    public let source: DialSource
    public let weight: Double
}

public struct MoodPoleLines: Sendable {
    public let low: String
    public let high: String
}

public struct PersonalityLore: Sendable {
    public let bands: [BandLimit]
    public let masterDials: [MasterDialLore]
    public let axes: [AxisLore]
    public let tagGroups: [VoiceTagGroup]
    public let situations: [Situation]
    public let patterns: [TraitPattern]
    /// "{label}" and "{intensity}" are filled from the nearest mood prototype.
    public let moodIntro: String
    public let moodRule: String
    public let moodPrototypes: [MoodPrototype]
    /// The mood a companion settles into when nothing is happening, per mood axis.
    public let restingMoodWeights: [MoodAxis: [RestWeight]]
    public let moodAxisLines: [MoodAxis: MoodPoleLines]

    /// The first band whose upper limit the value doesn't exceed; the last band otherwise.
    public func band(of value: Double) -> TraitBand {
        for limit in bands where value <= limit.upperLimit {
            return limit.band
        }
        return bands.last?.band ?? .mid
    }

    public func axisLore(_ axis: PersonalityAxis) -> AxisLore? {
        axes.first { $0.axis == axis }
    }

    public func masterDialLore(_ dial: MasterDial) -> MasterDialLore? {
        masterDials.first { $0.dial == dial }
    }

    /// The axis groups in the order they first appear, which is the order traits are written.
    public var axisGroupsInOrder: [String] {
        var seen: [String] = []
        for axisLore in axes where !seen.contains(axisLore.group) {
            seen.append(axisLore.group)
        }
        return seen
    }

    /// Warnings for the current dials, for whoever is choosing them; never sent to the model.
    public func warnings(for personality: CompanionPersonality) -> [String] {
        patterns.filter { $0.kind == .warning && $0.matches(personality) }.map(\.text)
    }
}
