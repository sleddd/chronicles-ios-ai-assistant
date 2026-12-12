import Foundation

/// Phase 6: relevant identity context and independent initiative. The system prompt carries a
/// compact, stable account of who the companion is; each message carries only what is relevant
/// now (interests the message touches). Never the whole identity every turn, and never an
/// instruction to perform it.
public enum IdentityContext {
    /// Most touched interests named in one moment.
    public static let touchedInterestLimit = 3

    /// The stable system-prompt section: interests by kind, tastes and values (honesty and
    /// intellectual independence always among them). Interests integrated by reflection live in
    /// the identity, so they appear here too.
    public static func stableText(identity: CompanionIdentity, companionName: String, personName: String?) -> String {
        let person = EngineTexts.personName(personName)
        var lines = [IdentityTexts.stableHeading]
        let interestLines: [(template: String, interests: [String])] = [
            (IdentityTexts.personInterestsLine, identity.personInterests ?? []),
            (IdentityTexts.sharedInterestsLine, identity.sharedInterests),
            (IdentityTexts.complementaryInterestsLine, identity.complementaryInterests),
            (IdentityTexts.independentInterestsLine, identity.independentInterests),
            (IdentityTexts.tastesLine, identity.aestheticTastes),
        ]
        for line in interestLines where !line.interests.isEmpty {
            lines.append(IdentityTexts.filled(line.template, list: line.interests))
        }
        lines.append(IdentityTexts.filled(IdentityTexts.valuesLine, list: valuesWithInvariants(identity.values)))
        if let avoided = identity.avoidedSubjects, !avoided.isEmpty {
            lines.append(IdentityTexts.filled(IdentityTexts.avoidedSubjectsLine, list: avoided))
        }
        lines.append(IdentityTexts.aiFactLine)
        return IdentityTexts.filled(lines.joined(separator: "\n"), companion: companionName, person: person)
    }

    /// The invariant values first, then the identity's own, without repeats.
    static func valuesWithInvariants(_ values: [String]) -> [String] {
        var combined = IdentityTaxonomy.invariantValues
        for value in values where !combined.contains(value) { combined.append(value) }
        return combined
    }

    /// For the per-message moment: the companion's interests this message touches. Nil when none.
    public static func momentText(identity: CompanionIdentity, message: String) -> String? {
        let touched = touchedInterests(identity: identity, message: message)
        return touched.isEmpty ? nil : IdentityTexts.filled(IdentityTexts.touchedInterestsLine, list: touched)
    }

    /// Every interest the companion holds, in identity order, as stored (names).
    static func allInterestNames(_ identity: CompanionIdentity) -> [String] {
        identity.sharedInterests + identity.complementaryInterests + identity.independentInterests
    }

    /// The taxonomy ids of the identity's interests (words the taxonomy doesn't know are left out).
    static func interestIDs(of identity: CompanionIdentity) -> Set<String> {
        Set(allInterestNames(identity).compactMap { interestName in IdentityTaxonomy.interestID(matching: interestName) })
    }

    /// The identity's interests the message names: taxonomy interests via detection, and the
    /// person's own interest words (not in the taxonomy) by phrase.
    static func touchedInterests(identity: CompanionIdentity, message: String) -> [String] {
        let detectedIDs = Set(IdentityEncounters.detect(in: message))
        let messageWords = IdentityEncounters.wordsOf(message)
        var touched: [String] = []
        for interestName in allInterestNames(identity) where touched.count < touchedInterestLimit && !touched.contains(interestName) {
            if let interestID = IdentityTaxonomy.interestID(matching: interestName) {
                if detectedIDs.contains(interestID) { touched.append(interestName) }
            } else if IdentityEncounters.containsPhrase(interestName, inWords: messageWords) {
                touched.append(interestName)
            }
        }
        return touched
    }
}
