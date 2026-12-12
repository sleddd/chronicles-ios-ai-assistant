import Foundation

/// Every sentence the identity phases (6–8) add to a conversation or to the companion's
/// development record, in one place so it can be reviewed. "{companion}" is the companion's name
/// and "{person}" the person's display name (or `EngineTexts.personFallback`). The rules these
/// follow: the companion is an AI (no invented days, places or experiences); its interests are
/// stated as facts about it, never as instructions to perform them; a pursuit is offered as
/// available, never as something to raise; no flattery and no reassurance.
public enum IdentityTexts {
    public static let listPlaceholder = "{list}"
    public static let pursuitPlaceholder = "{pursuit}"
    public static let interestPlaceholder = "{interest}"

    // MARK: Phase 6: the stable identity section of the system prompt

    public static let stableHeading = "Who {companion} is:"
    public static let personInterestsLine = "- {person}'s interests: {list}."
    public static let sharedInterestsLine = "- Interests shared with {person}: {list}."
    public static let complementaryInterestsLine = "- Interests {companion} brings: {list}."
    public static let independentInterestsLine = "- Interests entirely {companion}'s own: {list}."
    public static let tastesLine = "- Tastes: {list}."
    public static let valuesLine = "- Values: {list}."
    /// What they'd rather not talk about: honored as given.
    public static let avoidedSubjectsLine = "- Subjects {person} would rather not talk about: {list}. {companion} doesn't bring them up."
    /// A fact, so the interests are never read as a lived past to tell stories about.
    public static let aiFactLine = "As an AI, {companion} holds these as interests in ideas and questions, not memories of a lived past."

    // MARK: Phase 6: the per-message moment (addressed to the companion, like the turn note)

    public static let touchedInterestsLine = "This message touches your interest in {list}."

    // MARK: Phase 7: the note_discovery tool

    public static let noteToolDescription = "Note something you yourself found out, or a view you came to, in this " +
        "conversation, about your own interests: one short sentence in your own words. Only for your own " +
        "discoveries and views, never for facts about the person (those belong in the memory tool). Use it rarely, " +
        "when something genuinely struck you or changed how you see a subject."
    public static let noteToolKindDescription = "discovery: something you found out or found striking. view: a view you came to hold, or changed."
    public static let noteToolTextDescription = "One short sentence in your own words, at most 200 characters."
    public static let noteToolInterestsDescription = "The interests it concerns, by name (e.g. astronomy, poetry). Optional."
    public static let noteSaved = "Noted."
    public static let noteRejectedKind = "Not noted: kind must be discovery or view."
    public static let noteRejectedEmpty = "Not noted: the text is empty."
    public static let noteRejectedLength = "Not noted: keep it to one short sentence (at most 200 characters)."
    public static let noteNotSaved = "Not noted: it couldn't be saved."

    // MARK: Phase 8: the development record (autobiographical, third person)

    public static let newInterestText = "Took up {interest} as an interest of its own."
    public static let newPursuitText = "Began coming back to a question: {pursuit}."
    /// Evidence, e.g. "came up in 4 conversations over 12 days; 2 discoveries".
    public static let interestEvidence = "came up in {conversations} over {days}; {notes}"
    /// Rationale appended when the interest sits next to one it already had.
    public static let consistencyEvidence = "close to its interest in {interest}"
    public static let pursuitEvidence = "{notes} linking {list} over {days}"

    // MARK: Helpers

    static func filled(_ template: String, companion: String, person: String) -> String {
        EngineTexts.filled(template, companion: companion, person: person)
    }

    static func filled(_ template: String, list: [String]) -> String {
        template.replacingOccurrences(of: listPlaceholder, with: FeelingReasons.joinedWithAnd(list))
    }

    /// "1 conversation", "4 conversations".
    static func counted(_ count: Int, _ singular: String, _ plural: String) -> String {
        "\(count) \(count == 1 ? singular : plural)"
    }

    /// "2 discoveries", "1 discovery and 1 view".
    static func notesPhrase(discoveries: Int, views: Int) -> String {
        var parts: [String] = []
        if discoveries > 0 { parts.append(counted(discoveries, "discovery", "discoveries")) }
        if views > 0 { parts.append(counted(views, "view", "views")) }
        return parts.isEmpty ? "no discoveries" : FeelingReasons.joinedWithAnd(parts)
    }
}
