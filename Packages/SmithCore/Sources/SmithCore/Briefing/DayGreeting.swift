import Foundation

/// "Good morning" and "good night" (or "good evening"), said on their own: the start and the close of the day.
/// Only a message that is nothing but the greeting counts; "good morning, did the parcel
/// come?" is a question and is answered as one.
public enum DayGreeting: String, Sendable, Equatable {
    case morning, night

    public static func of(_ text: String, name: String = CompanionName.fallback) -> DayGreeting? {
        var words = text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        let names = Set(name.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
        words.removeAll { names.contains($0) }
        switch words.joined(separator: " ") {
        case "good morning", "morning", "good morning to you": return .morning
        case "good night", "goodnight", "night", "night night", "good night to you", "good evening", "evening": return .night
        default: return nil
        }
    }

    /// What the app tells Smith when they say it. Smith greets them as it would anyway and
    /// ends with an offer; the day is only gone through if they say yes.
    public func note(goalMention: Bool) -> String {
        switch self {
        case .morning:
            """
            They said good morning. Greet them as you normally would, and end by asking whether they would like you \
            to review their day. Do not go through their day, schedule, tasks or the weather in this reply. If they \
            say yes, review today only (the week is reviewed only when they ask for it separately)\(goalMention ? "; a plain mention of a goal in progress is welcome" : "").
            \(DayReview.style)
            """
        case .night:
            """
            They said good evening or good night. Reply as you normally would at the end of a day, and end by asking \
            whether they would like to review the day, manage anything left over, or add anything to remember. Do \
            not go through their day in this reply. If they say yes, review it the same short way: what still needs \
            them tonight (a dose not taken, a bill not marked paid), and what is left over from today. Move or change things only as they tell you. What they want remembered: a reminder (the reminders \
            tool) when it is for a moment to come, your memory when it is something to know about them.
            \(DayReview.style)
            """
        }
    }
}
