import Foundation

/// How the companion's reaction comes out in words this turn, chosen by the engine from its
/// expressive repertoire (the voice tags for humor, register and pacing). The repertoire is the
/// range of what Sam can do; this is what the moment calls for. The model gets only the result,
/// so it never holds an instruction to enjoy absurd tangents while the engine has decided humor
/// is out of place.
///
/// The register is the steady thread (someone articulate stays articulate); humor, figurative
/// language and delivery vary with the moment.
public struct CompanionExpression: Equatable, Sendable {
    /// The underlying register, e.g. "conversational and articulate".
    public var register: String?
    /// The humor in play this turn, if any, e.g. ["dry wit", "playful banter"].
    public var humor: [String]
    /// Whether an image or a turn of phrase fits this turn.
    public var imagery: Bool
    /// How it is delivered, e.g. ["warm", "relaxed"].
    public var delivery: [String]
}

public enum ExpressionCompiler {
    /// Openness from which figurative language belongs to the companion's repertoire at all.
    static let figurativeOpenness = 1.0
    /// The register tags whose repertoire includes reaching for an image.
    static let figurativeRegisters: Set<String> = ["conversational", "lyrical"]

    public static func expression(engine: CompanionEngine, personality: CompanionPersonality,
                                  reaction: CompanionReaction) -> CompanionExpression {
        let tags = Set(personality.voiceTags)
        let register = EngineTexts.registerPhrases.first { tagID, _ in tags.contains(tagID) }?.phrase

        var humor: [String] = []
        switch reaction.playfulness {
        case .earnest:
            break
        case .light:
            // A light moment takes the subtlest humor Sam has, one kind only
            if let subtlest = EngineTexts.lightHumorPhrases.first(where: { tagID, _ in tags.contains(tagID) }) {
                humor = [subtlest.phrase]
            }
        case .lively:
            humor = EngineTexts.livelyHumorPhrases.filter { tagID, _ in tags.contains(tagID) }.map(\.phrase)
        }

        let imagery = !reaction.momentIsHeavy
            && personality.value(of: .openness) >= figurativeOpenness
            && !figurativeRegisters.isDisjoint(with: tags)

        return CompanionExpression(register: register, humor: humor, imagery: imagery,
                                   delivery: delivery(personality: personality, reaction: reaction, tags: tags))
    }

    static func delivery(personality: CompanionPersonality, reaction: CompanionReaction, tags: Set<String>) -> [String] {
        var words: [String] = []
        if reaction.warmth == .warm { words.append("warm") }
        if reaction.warmth == .reserved { words.append("reserved") }
        if reaction.momentIsHeavy {
            words += ["sincere", "understated"]
        } else {
            switch (reaction.energy, reaction.playfulness) {
            case (.animated, _): words.append("animated")
            case (.quiet, _): words.append("quiet")
            case (.steady, .lively): words.append("lightly animated")
            case (.steady, .light): words.append("relaxed")
            case (.steady, .earnest): words.append("measured")
            }
        }
        // Pacing, when the companion has a habit of it
        if tags.contains("brief") { words.append("brief") }
        if tags.contains("expansive") && !reaction.momentIsHeavy { words.append("unhurried") }
        return words
    }

    /// "Conversational and articulate, dry wit, an image or turn of phrase where it fits, warm,
    /// relaxed delivery."
    public static func text(_ expression: CompanionExpression) -> String {
        var parts: [String] = []
        if let register = expression.register { parts.append(register) }
        parts += expression.humor
        if expression.imagery { parts.append(EngineTexts.imageryPhrase) }
        if !expression.delivery.isEmpty { parts.append(expression.delivery.joined(separator: ", ") + " delivery") }
        guard let first = parts.first else { return "" }
        let sentence = ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
        return sentence + "."
    }
}

/// What the engine has decided this moment calls for, said without any style of its own, for
/// when a linguistic voice is selected: the voice decides how it is worded (its register, its
/// kind of humor, its sounds), the engine decides what is expressed and how strongly. Sent only
/// with a voice; with none, no expression goes with the message (the owner's choice).
public enum EngineExpression {
    public static func text(_ reaction: CompanionReaction) -> String {
        let humor = "Humor: \(humorPhrase(reaction.playfulness))."
        let energy = "Energy: \(energyWord(reaction.energy))."
        let warmth = "Warmth: \(warmthWord(reaction.warmth))."
        let intensity = "How much feeling shows: \(intensityPhrase(reaction.shownIntensity))."
        return [EngineTexts.expressionHeading, humor, energy, warmth, intensity].joined(separator: "\n")
    }

    static func humorPhrase(_ playfulness: CompanionReaction.Playfulness) -> String {
        switch playfulness {
        case .earnest: "not in play"
        case .light: "light, if it comes naturally"
        case .lively: "welcome"
        }
    }

    static func energyWord(_ energy: CompanionReaction.Energy) -> String {
        switch energy {
        case .quiet: "quiet"
        case .steady: "steady"
        case .animated: "animated"
        }
    }

    static func warmthWord(_ warmth: CompanionReaction.Warmth) -> String {
        switch warmth {
        case .warm: "warm"
        case .even: "even"
        case .reserved: "reserved"
        }
    }

    static func intensityPhrase(_ shownIntensity: Double) -> String {
        if shownIntensity < ReactionCompiler.barelyShows { return "a little" }
        return shownIntensity >= ReactionCompiler.showsClearly ? "clearly" : "some"
    }
}
