import Foundation

/// The subjects they'd rather not talk about, matched against a line of text: by the identity
/// library's interests when the subject is one of them, and by its own words otherwise.
struct AvoidedSubjects {
    let interestIDs: Set<String>
    let words: [String]

    init(_ subjects: [String]) {
        interestIDs = Set(subjects.compactMap { subject in IdentityTaxonomy.interestID(matching: subject) })
        words = subjects.map { subject in subject.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { subject in !subject.isEmpty }
    }

    func touches(_ text: String) -> Bool {
        if !interestIDs.isDisjoint(with: InterestMatcher.detect(in: text)) { return true }
        let lowered = text.lowercased()
        return words.contains { subject in
            lowered.range(of: "\\b" + NSRegularExpression.escapedPattern(for: subject) + "\\b", options: .regularExpression) != nil
        }
    }
}

/// Something in their message that belongs in one of their Chronicles topics, recognised on the
/// device by words: their topic names themselves, and the usual cues for common kinds of topic
/// (meals, wins, exercise, sleep, media, symptoms, medication). The backstop for the on-device
/// model, so an offer to save never depends on anything arriving in time.
public enum TopicMention {
    /// Cues by kind of topic: a topic whose name holds one of `nameWords` is spotted by `pattern`.
    static let cues: [(nameWords: [String], pattern: String)] = [
        (["meal", "food", "eat", "nutrition", "diet"], MealMention.mealWords),
        (["win", "accomplish", "achievement", "progress"],
         #"\b(finished|shipped|launched|got it working|figured (it )?out|proud|nailed|accomplished|completed|managed to|fixed|solved|a win)\b"#),
        (["exercise", "workout", "fitness", "training", "movement"],
         #"\b(workout|worked out|gym|went for a (run|jog|walk|swim|ride|hike)|ran \d|jogged|walked \d|walked (to|around)|hiked|yoga|swam|lifted|cycling|bike ride|stretched)\b"#),
        (["sleep"], #"\b(slept|sleeping|nap|napped|insomnia|woke up|couldn't sleep|couldnt sleep)\b"#),
        (["media", "book", "movie", "film", "tv", "show", "music", "reading", "watch"],
         #"\b(watched|watching|reading|finished the book|listening to|binged|episode|movie|film|album|podcast|season)\b"#),
        (["symptom", "health", "pain"], #"\b(headache|migraine|nausea|nauseous|pain|sore|fever|dizzy|cough|cramps|flare)\b"#),
        (["medication", "med", "dose", "supplement"], #"\b(took my|meds|medication|pill|pills|dose|supplement)\b"#),
    ]

    /// The topics (of those given, by name) their message has something for.
    public static func spot(_ message: String, topics: [String]) -> [String] {
        let lowered = message.lowercased()
        return topics.filter { topic in
            let name = topic.lowercased()
            // The topic named outright ("for my Garden topic", "garden"), singular or plural
            let nameWords = name.split { character in !character.isLetter }.map(String.init).filter { word in word.count >= 4 }
            let named = nameWords.contains { word in
                let stem = word.hasSuffix("s") ? String(word.dropLast()) : word
                return lowered.range(of: "\\b" + NSRegularExpression.escapedPattern(for: stem) + "s?\\b", options: .regularExpression) != nil
            }
            if named { return true }
            return cues.contains { cue in
                cue.nameWords.contains { word in name.contains(word) }
                    && lowered.range(of: cue.pattern, options: .regularExpression) != nil
                    && (!cue.nameWords.contains("meal") || MealMention.mentionsMeal(message))
            }
        }
    }

    /// The guidance line's item for a topic spotted by words.
    public static func couldSaveItem(topic: String) -> String { "what they just mentioned → \(topic)" }
}

/// A meal in their message ("dinner", "I ate", "ordered…for delivery"), less what only sounds like one.
public enum MealMention {
    static let mealWords = #"\b(breakfast|brunch|lunch|dinner|supper|snack|snacking|dessert|takeout|take-out|delivery|ate|eaten|eating|ordered|ordering)\b"#
    /// Not a meal they had: a meeting at lunch, a lunch break, food only talked about as not had.
    static let notAMeal = #"\b(lunch (meeting|break)|dinner (meeting|party plans)|haven't eaten|havent eaten|didn't eat|didnt eat|not eating|skipped (breakfast|lunch|dinner))\b"#

    public static func mentionsMeal(_ message: String) -> Bool {
        message.range(of: mealWords, options: [.regularExpression, .caseInsensitive]) != nil
            && message.range(of: notAMeal, options: [.regularExpression, .caseInsensitive]) == nil
    }
}
