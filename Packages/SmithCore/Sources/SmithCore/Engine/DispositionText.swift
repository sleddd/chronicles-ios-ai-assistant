import Foundation

/// Turns trait values and mood into the natural-language disposition lines, in Oread's
/// lore/promptRules.js order: trait text (with its language lines), patterns, voice tags,
/// situational rules, mood, then the closing rule. Oread's action-voice and bodily mood lines
/// are left out, since the companion exists only in words.
public enum DispositionText {
    /// A mood dial at or beyond this distance from zero pulls in its low or high line.
    static let moodPoleThreshold = 0.6

    public static func lines(
        lore: PersonalityLore,
        personality: CompanionPersonality,
        mood: Mood,
        companionName: String
    ) -> [String] {
        traitLines(lore, personality)
            + patternLines(lore, personality)
            + tagLines(lore, personality)
            + interestLines(personality)
            + situationalLines(lore, personality)
            + moodLines(lore, mood)
            + [EngineTexts.filled(EngineTexts.closingRule, companion: companionName, person: EngineTexts.personFallback)]
    }

    /// The lasting identity for the system prompt: values and intellectual habits (the voice tags
    /// that aren't expression) and interests. Not here: the trait descriptions (the reaction
    /// engine's input) and the expressive tags (humor, register, pacing), which the engine
    /// chooses from turn by turn (`ExpressionCompiler`).
    public static func identityLines(lore: PersonalityLore, personality: CompanionPersonality, companionName: String) -> [String] {
        var lines: [String] = []
        for group in lore.tagGroups where !EngineTexts.expressiveTagGroups.contains(group.name) {
            for tag in group.tags where personality.voiceTags.contains(tag.id) { lines.append(tag.text) }
        }
        return lines + interestLines(personality) + [EngineTexts.identityClosing]
    }

    /// What doesn't change from turn to turn (traits, patterns, voice tags, interests, situational
    /// rules, the closing rule): the part that goes in the cached system prompt. The mood lines go
    /// with each message instead (`moodLines`).
    public static func baseLines(lore: PersonalityLore, personality: CompanionPersonality, companionName: String) -> [String] {
        traitLines(lore, personality)
            + patternLines(lore, personality)
            + tagLines(lore, personality)
            + interestLines(personality)
            + situationalLines(lore, personality)
            + [EngineTexts.filled(EngineTexts.closingRule, companion: companionName, person: EngineTexts.personFallback)]
    }

    /// Each trait's text for its band, then its description and reaction lines, group by group.
    static func traitLines(_ lore: PersonalityLore, _ personality: CompanionPersonality) -> [String] {
        var lines: [String] = []
        for group in lore.axisGroupsInOrder {
            for axisLore in lore.axes where axisLore.group == group {
                let band = lore.band(of: personality.value(of: axisLore.axis))
                if let text = axisLore.textByBand[band], !text.isEmpty {
                    lines.append(text)
                }
                if let language = axisLore.languageByBand[band] {
                    lines.append(language.description)
                    lines.append(language.reaction)
                }
            }
        }
        return lines
    }

    static func patternLines(_ lore: PersonalityLore, _ personality: CompanionPersonality) -> [String] {
        lore.patterns.filter { $0.kind == .pattern && $0.matches(personality) }.map(\.text)
    }

    /// Tags appear in lorebook order, not the order they were picked.
    static func tagLines(_ lore: PersonalityLore, _ personality: CompanionPersonality) -> [String] {
        var lines: [String] = []
        for group in lore.tagGroups {
            for tag in group.tags where personality.voiceTags.contains(tag.id) {
                lines.append(tag.text)
            }
        }
        return lines
    }

    static func interestLines(_ personality: CompanionPersonality) -> [String] {
        guard !personality.interests.isEmpty else { return [] }
        return [EngineTexts.interestsLine.replacingOccurrences(of: "{interests}", with: FeelingReasons.joinedWithAnd(personality.interests))]
    }

    static func situationalLines(_ lore: PersonalityLore, _ personality: CompanionPersonality) -> [String] {
        var lines: [String] = []
        for rule in personality.situationalRules {
            guard let axisLore = lore.axisLore(rule.axis),
                  let situation = lore.situations.first(where: { $0.id == rule.situation }) else { continue }
            let pole = rule.direction == .high ? axisLore.highPole : axisLore.lowPole
            lines.append(EngineTexts.situationalRule
                .replacingOccurrences(of: "{situation}", with: situation.text)
                .replacingOccurrences(of: "{shift}", with: rule.amount.word)
                .replacingOccurrences(of: "{pole}", with: pole.lowercased()))
        }
        return lines
    }

    /// The mood intro, each mood dial's line past the threshold, the mood's own line, the rule.
    static func moodLines(_ lore: PersonalityLore, _ mood: Mood) -> [String] {
        let label = lore.moodLabel(for: mood)
        var lines = [lore.moodIntro
            .replacingOccurrences(of: "{label}", with: label.label)
            .replacingOccurrences(of: "{intensity}", with: label.intensity)]
        for moodAxis in MoodAxis.allCases {
            guard let poleLines = lore.moodAxisLines[moodAxis] else { continue }
            if mood[moodAxis] <= -moodPoleThreshold {
                lines.append(poleLines.low)
            } else if mood[moodAxis] >= moodPoleThreshold {
                lines.append(poleLines.high)
            }
        }
        if !label.show.isEmpty {
            lines.append(label.show)
        }
        lines.append(lore.moodRule)
        return lines
    }
}
