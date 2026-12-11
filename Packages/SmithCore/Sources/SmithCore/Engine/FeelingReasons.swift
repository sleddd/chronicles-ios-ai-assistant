import Foundation

/// Where Sam's feeling comes from, ported from Oread prompt/describeFeeling.js. The lorebook's
/// mood lines say what Sam feels; these say why: what the person's last message meant, any hurt
/// carried since earlier, how worn Sam is, and how Sam feels about the person underneath it all.
/// A mood handed over with no cause is only a tone to put on; a mood with its reasons is
/// something a character can think about, hold to, or change their mind about. These are facts
/// about Sam's state, not instructions. Pure.
public enum FeelingReasons {
    /// How far an appraisal field must sit from zero before it is worth saying.
    static let feltGoalImpact = 0.3
    static let feltThreat = 0.5
    static let feltSafety = 0.5
    static let feltNovelty = 0.5
    static let feltLossOfControl = -0.3
    /// A hurt is "carried" once it has outlasted the turn it began in (a turn is two events:
    /// the person's message, then Sam's reply).
    static let eventsBeforeAHurtIsCarried = 2
    static let wornDownStress = 1.0
    /// Events looked back over for the person's last message.
    static let recentEventsToCheck = 2

    /// The lines, heading first, or [] when there is nothing to say.
    public static func lines(companionName: String, personName: String?, state: CompanionEngineState) -> [String] {
        let person = EngineTexts.personName(personName)
        let templates = [
            lastEventLine(state),
            carriedHurtLine(state),
            strainLine(state),
            regardLine(state.regard),
        ].compactMap { $0 }
        guard !templates.isEmpty else { return [] }
        return ([EngineTexts.feelingHeading] + templates).map { template in
            EngineTexts.filled(template, companion: companionName, person: person)
        }
    }

    static func qualities(of appraisal: Appraisal) -> [String] {
        var qualities: [String] = []
        if appraisal.goalImpact <= -feltGoalImpact {
            let wounding = EngineTuning.woundingMeanings.contains(appraisal.socialMeaning)
            qualities.append(wounding ? EngineTexts.qualityHurt : EngineTexts.qualityHardToHear)
        }
        if appraisal.goalImpact >= feltGoalImpact { qualities.append(EngineTexts.qualityFeltGood) }
        if appraisal.threat >= feltThreat { qualities.append(EngineTexts.qualityThreat) }
        if appraisal.safety >= feltSafety { qualities.append(EngineTexts.qualitySafe) }
        if appraisal.novelty >= feltNovelty { qualities.append(EngineTexts.qualityUnexpected) }
        if appraisal.control <= feltLossOfControl { qualities.append(EngineTexts.qualityOutOfHands) }
        return qualities
    }

    static func joinedWithAnd(_ parts: [String]) -> String {
        guard parts.count > 1, let last = parts.last else { return parts.joined() }
        return parts.dropLast().joined(separator: ", ") + " and " + last
    }

    /// The person's newest message among the last events, as against Sam's own reply.
    static func lastPersonMessage(_ state: CompanionEngineState) -> LedgerEntry? {
        state.ledger.suffix(recentEventsToCheck).reversed().first { $0.from == .personMessage }
    }

    static func lastEventLine(_ state: CompanionEngineState) -> String? {
        guard let entry = lastPersonMessage(state) else { return nil }
        let meaning = EngineTexts.socialMeaningPhrase(entry.appraisal.socialMeaning)
        let qualities = joinedWithAnd(qualities(of: entry.appraisal))
        switch (meaning, qualities.isEmpty) {
        case (let meaning?, false):
            return EngineTexts.lastEventWithMeaningAndQualities
                .replacingOccurrences(of: "{meaning}", with: meaning)
                .replacingOccurrences(of: "{qualities}", with: qualities)
        case (let meaning?, true):
            return EngineTexts.lastEventWithMeaning.replacingOccurrences(of: "{meaning}", with: meaning)
        case (nil, false):
            return EngineTexts.lastEventWithQualities.replacingOccurrences(of: "{qualities}", with: qualities)
        case (nil, true):
            return nil
        }
    }

    static func carriedHurtLine(_ state: CompanionEngineState) -> String? {
        guard let hurt = state.hurt, state.eventCount - hurt.sinceEvent >= eventsBeforeAHurtIsCarried else { return nil }
        var origin = ""
        if let meaning = hurt.socialMeaning.flatMap(EngineTexts.socialMeaningPhrase) {
            origin = EngineTexts.carriedHurtOrigin.replacingOccurrences(of: "{meaning}", with: meaning)
        }
        return EngineTexts.carriedHurt.replacingOccurrences(of: "{origin}", with: origin)
    }

    static func strainLine(_ state: CompanionEngineState) -> String? {
        state.stress >= wornDownStress ? EngineTexts.strain : nil
    }

    static func regardLine(_ regard: Double) -> String? {
        guard let phrase = EngineTexts.regardPhrases.first(where: { regard >= $0.atLeast })?.phrase else { return nil }
        return EngineTexts.regard.replacingOccurrences(of: "{regard}", with: phrase)
    }
}
