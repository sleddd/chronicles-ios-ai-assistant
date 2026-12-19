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
/// local time (and the gap since their last message, when there is one worth knowing), and how
/// {companion} is feeling, as prose.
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
            EngineTexts.howYoureFeelingHeading + "\n" + EmotionalState.prose(engine: engine, personality: personality, state: state)
                + "\n\n" + EngineTexts.feelingColours,
        ]
        return EngineTexts.filled(sections.joined(separator: "\n\n"), companion: companion, person: person)
    }
}

/// {companion}'s own feelings, read from what the engine worked out (mood, curiosity, playfulness,
/// affection, energy, strain, a hurt carried) and said as prose, so {companion} can be content but
/// concerned, or playful but tired. Nothing is read into the person's feelings here: {companion} has their words.
public enum EmotionalState {
    /// Regard from which affection reads as strong.
    static let strongRegard = 0.5
    /// Openness (the personality dial) from which curiosity reads as high, and below which low.
    static let curiousOpenness = 1.0
    static let incuriousOpenness = -1.0
    /// How new what they said was before it stirs curiosity whatever the personality.
    static let stirringNovelty = 0.5

    /// Sam's feelings, said the way a person would put it (the owner, 18 December 2026): "You're feeling
    /// content and relaxed. You're particularly curious at the moment, moderately playful and feeling
    /// very affectionate toward {person}." Sam's own feelings only, nothing read into theirs.
    public static func prose(engine: CompanionEngine, personality: CompanionPersonality, state: CompanionEngineState) -> String {
        let reaction = ReactionCompiler.reaction(engine: engine, personality: personality, state: state)
        let lastMessage = FeelingReasons.lastPersonMessage(state)?.appraisal
        // ("neutral" is the engine's word for a mood near rest; said as a person would say it)
        let feeling = reaction.feeling.hasPrefix("neutral") ? "even-keeled" + reaction.feeling.dropFirst("neutral".count) : reaction.feeling
        var sentences = ["You're feeling \(feeling)."]
        let opennessDial = personality.value(of: .openness)
        let curious = (lastMessage?.novelty ?? 0) >= stirringNovelty || opennessDial >= curiousOpenness ? "particularly curious at the moment"
            : opennessDial <= incuriousOpenness ? "not especially curious just now" : "fairly curious"
        let playful = switch reaction.playfulness {
        case .earnest: "not in a playful mood"
        case .light: "moderately playful"
        case .lively: "very playful"
        }
        let fond = state.regard >= strongRegard ? "feeling very affectionate toward {person}" : "feeling warmly toward {person}"
        sentences.append("You're \(curious), \(playful) and \(fond).")
        switch reaction.energy {
        case .animated: sentences.append("You're full of energy.")
        case .quiet: sentences.append("Your energy is low.")
        case .steady: break
        }
        if state.stress >= FeelingReasons.wornDownStress { sentences.append("You're a little worn down.") }
        if FeelingReasons.carriedHurtLine(state) != nil, let hurt = state.hurt {
            sentences.append("You're still carrying a hurt from earlier" + (hurt.socialMeaning.flatMap(EngineTexts.socialMeaningPhrase).map { ", from \($0)" } ?? "") + ".")
        }
        return sentences.joined(separator: " ")
    }
}

/// The core identity: the system prompt's opening (who is who), then each section of
/// `EngineTexts.coreSections` under its heading. Permanent instructions live here and nowhere else.
public enum CompanionSystemPrompt {
    /// Who is who, Identity, the selected voice (with its voice cues when spoken), then last night's
    /// opening paragraphs and "How {companion} talks with {person}" rules (the owner, 18 December 2026,
    /// night: in place of "Being {companion}" and "Capabilities"), then Expressive delivery.
    public static func text(engine: CompanionEngine, personality: CompanionPersonality, personName: String?, voice: String? = nil) -> String {
        let person = EngineTexts.personName(personName)
        let core = EngineTexts.coreSections.map { section in "## \(section.heading)\n\(section.text)" }
        let identity = core.filter { section in section.hasPrefix("## Identity\n") }
        let rest = core.filter { section in !section.hasPrefix("## Identity\n") }
        let rules = ([EngineTexts.ownerRulesHeading] + EngineTexts.ownerRules).joined(separator: "\n")
        let voiceSection = voice.flatMap { text in text.isEmpty ? nil : [text] } ?? []
        let sections = [EngineTexts.whoIsWho] + identity + voiceSection + EngineTexts.openingParagraphs + [rules] + rest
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
