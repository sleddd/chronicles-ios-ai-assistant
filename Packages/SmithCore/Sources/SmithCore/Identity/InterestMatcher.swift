import Foundation

/// Finds the library's interests named in a line of text ("the history of science", "F1"): used to
/// keep what they'd rather not talk about out of the guidance.
public enum InterestMatcher {
    /// Aliases too common in everyday speech to count as an interest coming up ("what type of",
    /// "some space", "that rocks"). They still match questionnaire answers; detection skips them.
    public static let everydayAliases: Set<String> = [
        "type", "space", "rocks", "watches", "reading", "weather", "composition", "codes", "tea",
    ]

    /// One way of writing an interest, as a sequence of lowercased words.
    struct Spelling: Sendable {
        let words: [String]
        let interestID: String
    }

    /// Every detectable spelling, longest first, so "the history of science" wins over "history".
    static let spellings: [Spelling] = {
        var seen: Set<[String]> = []
        var spellings: [Spelling] = []
        for interest in IdentityTaxonomy.interests {
            for spelling in [interest.name, interest.id.replacingOccurrences(of: "_", with: " ")] + interest.aliases {
                guard !everydayAliases.contains(spelling.lowercased()) else { continue }
                var words = wordsOf(spelling)
                // "the ocean" is also just "ocean"
                if words.count > 1, words.first == "the" { words.removeFirst() }
                guard !words.isEmpty, seen.insert(words).inserted else { continue }
                spellings.append(Spelling(words: words, interestID: interest.id))
            }
        }
        return spellings.sorted { first, second in first.words.count > second.words.count }
    }()

    /// Lowercased words: letters and digits only, so matches fall on word boundaries and "art"
    /// is never found inside "start".
    static func wordsOf(_ text: String) -> [String] {
        text.lowercased()
            .split { character in !(character.isLetter || character.isNumber) }
            .map(String.init)
    }

    /// Taxonomy interest ids the text names, by name or alias, in the order they first appear.
    public static func detect(in text: String) -> [String] {
        let words = wordsOf(text)
        var found: [String] = []
        var position = 0
        while position < words.count {
            let match = spellings.first { spelling in matches(spelling.words, in: words, at: position) }
            if let match {
                if !found.contains(match.interestID) { found.append(match.interestID) }
                position += match.words.count
            } else {
                position += 1
            }
        }
        return found
    }

    /// Whether the phrase's words appear together in the text's words (for the person's own
    /// interest words that the taxonomy doesn't know).
    static func containsPhrase(_ phrase: String, inWords words: [String]) -> Bool {
        let phraseWords = wordsOf(phrase)
        guard !phraseWords.isEmpty, phraseWords.count <= words.count else { return false }
        return (0...(words.count - phraseWords.count)).contains { position in matches(phraseWords, in: words, at: position) }
    }

    static func matches(_ phraseWords: [String], in words: [String], at position: Int) -> Bool {
        guard position + phraseWords.count <= words.count else { return false }
        return phraseWords.indices.allSatisfy { offset in words[position + offset] == phraseWords[offset] }
    }

}
