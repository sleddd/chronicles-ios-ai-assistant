import Foundation

/// Every sentence the companion section of the system prompt uses, in one place so it can be
/// reviewed. "{companion}" is the companion's name and "{person}" the person's display name (or
/// `EngineTexts.personFallback`). What the companion knows of them is stated as facts, never as
/// instructions; nothing here defines the companion's own interests or tastes.
public enum IdentityTexts {
    public static let listPlaceholder = "{list}"

    public static let aboutThemHeading = "What {companion} knows about {person} from getting to know them:"
    public static let interestsLine = "- {person}'s interests: {list}."
    public static let ratherNotLine = "- Subjects {person} would rather not talk about: {list}. {companion} doesn't bring them up."
    public static let likesLine = "- {person} likes: {list}."
    public static let dislikesLine = "- {person} dislikes: {list}."
    /// The base: what the companion always holds to, whoever it is talking with.
    public static let valuesLine = "{companion} always holds to {list}."

    static func filled(_ template: String, companion: String, person: String) -> String {
        EngineTexts.filled(template, companion: companion, person: person)
    }

    static func filled(_ template: String, list: [String]) -> String {
        template.replacingOccurrences(of: listPlaceholder, with: FeelingReasons.joinedWithAnd(list))
    }
}
