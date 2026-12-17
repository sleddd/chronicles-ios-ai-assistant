import Foundation

/// The three mood axes (PAD).
public enum MoodAxis: String, CaseIterable, Codable, Sendable {
    case pleasure
    case arousal
    case dominance
}

/// Mood as a point in PAD space (pleasure, arousal, dominance), each on the −2…2 dial.
/// Ported from Oread lore/mood.js.
public struct Mood: Codable, Sendable, Equatable {
    public var pleasure: Double
    public var arousal: Double
    public var dominance: Double

    public static let neutral = Mood(pleasure: 0, arousal: 0, dominance: 0)

    public init(pleasure: Double, arousal: Double, dominance: Double) {
        self.pleasure = pleasure
        self.arousal = arousal
        self.dominance = dominance
    }

    public subscript(axis: MoodAxis) -> Double {
        get {
            switch axis {
            case .pleasure: pleasure
            case .arousal: arousal
            case .dominance: dominance
            }
        }
        set {
            switch axis {
            case .pleasure: pleasure = newValue
            case .arousal: arousal = newValue
            case .dominance: dominance = newValue
            }
        }
    }
}

/// The mood's name: the nearest lorebook prototype, with a word for how strong it is.
public struct MoodLabel: Sendable, Equatable {
    public let label: String
    /// ", strongly", ", faintly" or "".
    public let intensity: String
    public let show: String
    /// A second feeling close behind the first ("curious"), for nuance; nil when none is near.
    public var undertone: String? = nil
}

extension Optional where Wrapped == String {
    /// The text, or "" for none.
    var orEmpty: String { self ?? "" }
}

extension PersonalityLore {
    private static let neutralLabel = "neutral"
    /// Prototypes live in −1…1, so the dials are halved before comparing.
    private static let dialToPrototypeScale = 2.0
    private static let strongIntensityDistance = 1.1
    private static let faintIntensityDistance = 0.35
    /// A second mood counts as an undertone when it is no further than this many times the first's
    /// (squared) distance, or within this distance outright.
    private static let undertoneRatio = 2.5
    private static let undertoneFloor = 0.06

    public func moodLabel(for mood: Mood) -> MoodLabel {
        let scaledPleasure = mood.pleasure / Self.dialToPrototypeScale
        let scaledArousal = mood.arousal / Self.dialToPrototypeScale
        let scaledDominance = mood.dominance / Self.dialToPrototypeScale
        var nearest: MoodPrototype?
        var nearestDistance = Double.infinity
        var ranked: [(prototype: MoodPrototype, distance: Double)] = []
        for prototype in moodPrototypes {
            let pleasureGap = prototype.pleasure - scaledPleasure
            let arousalGap = prototype.arousal - scaledArousal
            let dominanceGap = prototype.dominance - scaledDominance
            let distance = pleasureGap * pleasureGap + arousalGap * arousalGap + dominanceGap * dominanceGap
            ranked.append((prototype, distance))
            if distance < nearestDistance {
                nearestDistance = distance
                nearest = prototype
            }
        }
        let label = nearest?.label ?? Self.neutralLabel
        let distanceFromNeutral = (scaledPleasure * scaledPleasure + scaledArousal * scaledArousal
            + scaledDominance * scaledDominance).squareRoot()
        var intensity = ""
        if label != Self.neutralLabel {
            if distanceFromNeutral > Self.strongIntensityDistance {
                intensity = ", strongly"
            } else if distanceFromNeutral < Self.faintIntensityDistance {
                intensity = ", faintly"
            }
        }
        // A second feeling close behind (not neutral, not the same): the mood's nuance
        let second = ranked.sorted { $0.distance < $1.distance }.dropFirst().first
        let undertone = second.flatMap { candidate -> String? in
            guard candidate.prototype.label != Self.neutralLabel, candidate.prototype.label != label,
                  candidate.distance <= max(nearestDistance * Self.undertoneRatio, Self.undertoneFloor) else { return nil }
            return candidate.prototype.label
        }
        return MoodLabel(label: label, intensity: intensity, show: nearest?.show ?? "", undertone: undertone)
    }
}
