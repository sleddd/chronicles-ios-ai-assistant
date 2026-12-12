import Foundation

/// The companion section of the system prompt: what it knows about them from getting to know them
/// (their interests, what they'd rather not talk about, their likes and dislikes), and the values it
/// always holds to. Nothing about the companion's own interests: those are its own, in its memory.
public enum IdentityContext {
    public static func stableText(identity: CompanionIdentity, companionName: String, personName: String?) -> String {
        let person = EngineTexts.personName(personName)
        let about = identity.aboutThem
        var lines: [String] = []
        let known: [(template: String, items: [String])] = [
            (IdentityTexts.interestsLine, about.interests),
            (IdentityTexts.ratherNotLine, about.ratherNotTalkAbout),
            (IdentityTexts.likesLine, about.likes),
            (IdentityTexts.dislikesLine, about.dislikes),
        ]
        for line in known where !line.items.isEmpty {
            lines.append(IdentityTexts.filled(line.template, list: line.items))
        }
        if !lines.isEmpty { lines.insert(IdentityTexts.aboutThemHeading, at: 0) }
        lines.append(IdentityTexts.filled(IdentityTexts.valuesLine, list: IdentityTaxonomy.invariantValues))
        return IdentityTexts.filled(lines.joined(separator: "\n"), companion: companionName, person: person)
    }
}
