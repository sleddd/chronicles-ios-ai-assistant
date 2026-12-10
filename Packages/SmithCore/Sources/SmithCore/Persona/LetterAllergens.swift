import Foundation

// What they are allergic to, so a letter never offers it, not even in passing.

extension LetterMemory {
    /// Allergens from what they wrote ("Allergic to eggs and coffee" → egg, coffee), with the
    /// foods made from them (eggs → mayonnaise, omelette, custard…; Chronicles' own table).
    ///
    /// Only the allergen is taken from a sentence, never its other words ("a severe peanut
    /// allergy since childhood" is about peanuts, not childhood): what the table knows, what
    /// follows "to" or "of" ("allergic to latex"), and what stands just before "allergy".
    /// A line that is only the thing itself ("Eggs") is taken whole.
    public static func allergenWords(_ written: [String]) -> [String] {
        var foundAllergens: [String] = []
        func add(_ word: String) {
            // "eggs" → "egg" (short words too, which `stem` leaves alone)
            let singular = word.count > 3 && word.hasSuffix("s") && !word.hasSuffix("ss") && !word.hasSuffix("us") ? String(word.dropLast()) : word
            foundAllergens.append(singular)
            if let key = allergenAlias[singular] ?? allergenAlias[word] { foundAllergens += allergenFoods[key] ?? [] }
        }
        for line in written {
            let lower = straightApostrophes(line.lowercased())
            let isSentence = allergyMarkers.contains { lower.contains($0) }
            // One clause at a time: what follows "to" stops where the clause does
            for clause in lower.split(whereSeparator: { ".;:!?()".contains($0) }) {
                let words = clause.split(whereSeparator: { !$0.isLetter && $0 != "-" }).map(String.init)
                guard isSentence else { words.filter { !allergyFiller.contains($0) }.forEach(add); continue }
                for (wordIndex, word) in words.enumerated() {
                    let single = word.count > 3 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : word
                    if allergenAlias[single] != nil || allergenAlias[word] != nil || knownFoods.contains(single) || knownFoods.contains(word) {
                        add(word)
                    } else if word == "to" || word == "of", wordIndex > 0, allergyLeadIns.contains(words[wordIndex - 1]) {
                        // The list that follows: "to eggs, coffee and latex"
                        for next in words[(wordIndex + 1)...] {
                            if clauseEnders.contains(next) { break }
                            if !allergyFiller.contains(next) { add(next) }
                        }
                    } else if allergyNouns.contains(word), wordIndex > 0, !allergyFiller.contains(words[wordIndex - 1]), !clauseEnders.contains(words[wordIndex - 1]) {
                        // "a latex allergy"
                        add(words[wordIndex - 1])
                    }
                }
            }
        }
        var seen = Set<String>()
        return foundAllergens.filter { $0.count >= 3 && seen.insert($0).inserted }
    }

    /// Foods from the list in a letter, as written.
    public static func allergens(in letter: String, words: [String]) -> [String] {
        words.filter { allergen in
            letter.range(of: "\\b\(NSRegularExpression.escapedPattern(for: allergen))(s|es)?\\b", options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    /// A line with one of these is a sentence about an allergy, not just the thing's name.
    static let allergyMarkers = ["allerg", "intoleran", "sensitiv", "anaphyla", "react"]
    static let allergyNouns: Set<String> = ["allergy", "allergies", "intolerance", "intolerances", "sensitivity", "sensitivities"]
    /// The words "to" or "of" must follow for what comes next to be the allergen
    /// ("allergic to", "intolerant of"), so "loves to cook" names nothing.
    static let allergyLeadIns: Set<String> = [
        "allergic", "intolerant", "sensitive", "allergy", "allergies", "intolerance", "sensitivity", "reaction",
        "reactions", "react", "reacts", "reacted",
    ]
    /// Where the list after "to" or "of" ends.
    static let clauseEnders: Set<String> = [
        "since", "because", "but", "so", "when", "while", "which", "that", "who", "if", "though", "although", "for",
        "from", "in", "on", "at", "as", "after", "before", "until", "unless", "is", "are", "was", "were", "makes",
        "gives", "causes", "runs",
    ]
    static let allergyFiller: Set<String> = [
        "allergic", "allergy", "allergies", "allergen", "intolerant", "intolerance", "sensitive", "sensitivity", "to", "and",
        "or", "is", "am", "im", "i", "i'm", "she", "he", "they", "are", "severe", "severely", "mild", "mildly", "very", "has",
        "have", "an", "a", "the", "of", "can", "cant", "can't", "eat", "drink", "no", "any", "all", "with", "reaction",
        "reactions", "anaphylaxis", "anaphylactic", "especially", "particularly", "mainly", "mostly", "also", "including",
        "like", "such", "some", "most", "certain", "kinds", "kind", "types", "type", "things", "foods", "food", "products",
        "anything", "everything", "containing", "contains", "raw", "cooked", "fresh", "tree", "my", "their", "his", "her",
        "both", "even", "small", "amounts", "traces", "trace",
    ]
    static let allergenAlias: [String: String] = [
        "dairy": "milk", "lactose": "milk", "milk": "milk", "egg": "egg", "gluten": "wheat", "wheat": "wheat",
        "peanut": "peanut", "nut": "tree nut", "shellfish": "shellfish", "seafood": "shellfish", "crustacean": "shellfish",
        "fish": "fish", "soy": "soy", "soya": "soy", "sesame": "sesame",
    ]
    static let allergenFoods: [String: [String]] = [
        "milk": ["milk", "dairy", "cheese", "butter", "cream", "yogurt", "yoghurt", "latte", "cappuccino", "ice cream", "custard", "whey"],
        "egg": ["egg", "mayonnaise", "mayo", "meringue", "aioli", "omelette", "omelet", "frittata", "quiche", "custard", "hollandaise", "souffle", "soufflé"],
        "wheat": ["bread", "pasta", "flour", "toast", "croissant", "bagel", "pancake", "waffle", "pastry", "noodle", "cake"],
        "peanut": ["peanut", "groundnut"],
        "tree nut": ["almond", "cashew", "walnut", "pecan", "pistachio", "hazelnut", "macadamia", "praline", "marzipan", "nutella"],
        "shellfish": ["shrimp", "prawn", "crab", "lobster", "scallop", "clam", "mussel", "oyster", "squid", "calamari"],
        "fish": ["salmon", "tuna", "cod", "anchovy", "trout", "sardine", "mackerel", "halibut"],
        "soy": ["soy", "tofu", "tempeh", "edamame", "miso", "tamari"],
        "sesame": ["sesame", "tahini", "hummus"],
    ]
    /// Every food the table names, for spotting one in a sentence.
    static let knownFoods: Set<String> = Set(allergenFoods.values.joined())
}
