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

/// What goes with each of the person's messages in the app: the head of the current context, the
/// local time (and the gap since their last message, when there is one worth knowing), and
/// {companion}'s emotional state. Facts about the moment only: how to respond is the core identity's.
public enum MomentNote {
    public static func text(
        engine: CompanionEngine,
        personality: CompanionPersonality,
        state: CompanionEngineState,
        personName: String?,
        now: Date,
        timeZone: TimeZone,
        previousMessageAt: Date?
    ) -> String {
        let companion = engine.companionName
        let person = EngineTexts.personName(personName)
        var time = TimeNote.formatted(now, timeZone)
        let gap = now.timeIntervalSince(previousMessageAt ?? now)
        if gap >= TimeNote.noticeableGap {
            time += " (" + EngineTexts.sinceLastMessage.replacingOccurrences(of: "{gap}", with: TimeNote.describeGap(gap)) + ")"
        }
        let sections = [
            EngineTexts.contextHeading,
            EngineTexts.localTimeHeading + "\n" + time,
            ([EngineTexts.emotionalStateHeading] + EmotionalState.lines(engine: engine, personality: personality, state: state,
                                                                       personName: personName)).joined(separator: "\n")
                + "\n\n" + EngineTexts.expressMood,
        ]
        return EngineTexts.filled(sections.joined(separator: "\n\n"), companion: companion, person: person)
    }
}

/// {companion}'s emotional state as a few independent dimensions (the owner's, 18 December 2026),
/// read from what the engine worked out: so {companion} can be content but concerned, or playful
/// but sympathetic, and the model interprets the combination. Words, never instructions.
public enum EmotionalState {
    /// Regard from which affection reads as strong.
    static let strongRegard = 0.5
    /// Openness (the personality dial) from which curiosity reads as high, and below which low.
    static let curiousOpenness = 1.0
    static let incuriousOpenness = -1.0
    /// How new what they said was before it stirs curiosity whatever the personality.
    static let stirringNovelty = 0.5

    public static func lines(engine: CompanionEngine, personality: CompanionPersonality, state: CompanionEngineState,
                             personName: String?) -> [String] {
        let reaction = ReactionCompiler.reaction(engine: engine, personality: personality, state: state)
        let lastMessage = FeelingReasons.lastPersonMessage(state)?.appraisal
        var energy = EngineExpression.energyWord(reaction.energy)
        if state.stress >= FeelingReasons.wornDownStress { energy += ", worn by strain" }
        let openness = reaction.shownIntensity >= ReactionCompiler.showsClearly ? EngineTexts.levelHigh : EngineTexts.levelModerate
        let playfulness = switch reaction.playfulness {
        case .earnest: EngineTexts.levelLow
        case .light: EngineTexts.levelModerate
        case .lively: EngineTexts.levelHigh
        }
        let opennessDial = personality.value(of: .openness)
        let curiosity = (lastMessage?.novelty ?? 0) >= stirringNovelty || opennessDial >= curiousOpenness ? EngineTexts.levelHigh
            : opennessDial <= incuriousOpenness ? EngineTexts.levelLow : EngineTexts.levelModerate
        var lines = [
            "- Mood: " + reaction.feeling,
            "- Energy: " + energy,
            "- Affection toward {person}: " + (state.regard >= strongRegard ? "strong" : "warm"),
            "- Emotional openness: " + openness,
            "- Playfulness: " + playfulness,
            "- Curiosity: " + curiosity,
        ]
        if let current = currentReaction(reaction, lastMessage: lastMessage, personName: personName) { lines.append("- Current reaction: " + current) }
        // A hurt that has outlasted the turn it began in
        if FeelingReasons.carriedHurtLine(state) != nil, let hurt = state.hurt {
            lines.append("- Still carrying: a hurt from earlier" + (hurt.socialMeaning.flatMap(EngineTexts.socialMeaningPhrase).map { ", from \($0)" } ?? ""))
        }
        return lines
    }

    /// The immediate response to their message: what {companion} feels with them, what it meant
    /// and how it landed. Nil when it stirred nothing in particular.
    static func currentReaction(_ reaction: CompanionReaction, lastMessage: Appraisal?, personName: String?) -> String? {
        var parts: [String] = []
        switch reaction.empathy {
        case .feelsFor(let feeling)?: parts.append("feels for {person}, who sounds \(feeling)")
        case .sharesIn(let feeling)?: parts.append("shares in {person}'s \(feeling)")
        case nil: break
        }
        if let meaning = reaction.basis { parts.append("what {person} said came as \(meaning)") }
        if let lastMessage {
            let qualities = FeelingReasons.qualities(of: lastMessage)
            if !qualities.isEmpty { parts.append(FeelingReasons.joinedWithAnd(qualities)) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }
}

/// The core identity: the system prompt's opening (who is who), then each section of
/// `EngineTexts.coreSections` under its heading. Permanent instructions live here and nowhere else.
public enum CompanionSystemPrompt {
    public static func text(engine: CompanionEngine, personality: CompanionPersonality, personName: String?) -> String {
        let person = EngineTexts.personName(personName)
        let sections = [EngineTexts.whoIsWho] + EngineTexts.coreSections.map { section in "## \(section.heading)\n\(section.text)" }
        return sections.map { section in EngineTexts.filled(section, companion: engine.companionName, person: person) }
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
