import Foundation

/// The per-turn note appended to the person's newest message, adapted from Oread's scene note
/// and character sheet: the real-world time, how Sam speaks and carries themselves right now
/// (the effective personality and mood), and where Sam's feeling comes from. It changes every
/// turn, so it stays out of the cached stable prefix.
public enum TurnNote {
    public static func text(
        engine: CompanionEngine,
        basePersonality: CompanionPersonality,
        state: CompanionEngineState,
        personName: String?,
        now: Date,
        timeZone: TimeZone,
        previousMessageAt: Date?
    ) -> String {
        let companion = engine.companionName
        let person = EngineTexts.personName(personName)
        let effective = engine.effectivePersonality(base: basePersonality, state: state)
        let disposition = [EngineTexts.filled(EngineTexts.dispositionHeading, companion: companion, person: person)]
            + DispositionText.lines(lore: engine.lore, personality: effective, mood: state.mood, companionName: companion)
            + FeelingReasons.lines(companionName: companion, personName: personName, state: state)
        let sections = [
            EngineTexts.noteOpening,
            TimeNote.text(now: now, timeZone: timeZone, previousMessageAt: previousMessageAt,
                          companionName: companion, personName: personName),
            disposition.joined(separator: "\n"),
        ]
        return sections.joined(separator: "\n\n")
    }
}

/// What goes with each of the person's messages in the app: the note's opening, the time and the
/// gap since their last message, and Sam's current reaction as the engine compiled it (the
/// feeling, how much of it shows) with where that feeling comes from. The expression the engine
/// can choose (ExpressionCompiler) is not sent, at the owner's request (2026-12-11).
public enum MomentNote {
    public static func text(
        engine: CompanionEngine,
        personality: CompanionPersonality,
        state: CompanionEngineState,
        personName: String?,
        now: Date,
        timeZone: TimeZone,
        previousMessageAt: Date?,
        includesExpression: Bool = false
    ) -> String {
        let companion = engine.companionName
        let reaction = ReactionCompiler.reaction(engine: engine, personality: personality, state: state)
        let feeling = [EngineTexts.reactionHeading, ReactionCompiler.text(reaction, companionName: companion, personName: personName)]
            + FeelingReasons.lines(companionName: companion, personName: personName, state: state)
            + [EngineTexts.filled(EngineTexts.reactionComesThrough, companion: companion, person: EngineTexts.personName(personName))]

        // How they seem goes in the guidance for the reply (ReplyGuidance), with what to do with it
        let sections = [
            EngineTexts.noteOpening,
            TimeNote.text(now: now, timeZone: timeZone, previousMessageAt: previousMessageAt,
                          companionName: companion, personName: personName),
            feeling.joined(separator: "\n"),
        ]
        // With a linguistic voice: what to express, for the voice to word
        let expression = includesExpression ? [EngineExpression.text(reaction)] : []
        return (sections + expression).joined(separator: "\n\n")
    }
}

/// The engine's part of the system prompt: who is who, and the owner's rules of 16 December
/// (`EngineTexts.ownerRules`). The older conduct rules (`StablePrefix`) and the lasting identity
/// (`DispositionText.identityLines`) are kept in the engine but not sent, at the owner's request
/// (2026-12-11): what Sam needs each turn is the current reaction, which goes with the message.
public enum CompanionSystemPrompt {
    public static func text(engine: CompanionEngine, personality: CompanionPersonality, personName: String?) -> String {
        let person = EngineTexts.personName(personName)
        let rules = ([EngineTexts.ownerRulesHeading] + EngineTexts.ownerRules).joined(separator: "\n")
        return ([EngineTexts.whoIsWho] + EngineTexts.openingParagraphs + [rules])
            .map { line in EngineTexts.filled(line, companion: engine.companionName, person: person) }
            .joined(separator: "\n\n")
    }
}

/// The stable system-prompt block: Oread's conduct rules, adapted for one companion and one
/// person. It doesn't change from turn to turn, so it can be cached.
public enum StablePrefix {
    public static func text(companionName: String, personName: String?) -> String {
        let person = EngineTexts.personName(personName)
        return ([EngineTexts.conductOpening] + EngineTexts.conductRules)
            .map { line in EngineTexts.filled(line, companion: companionName, person: person) }
            .joined(separator: "\n")
    }
}
