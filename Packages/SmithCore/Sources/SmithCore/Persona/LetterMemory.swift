import Foundation

/// What earlier letters have already said, so a new letter never says it again.
///
/// Letters tend to circle the same few details when every request carries the same
/// list of facts and earlier letters are shown only in part. This works out, on the device, which specific details the
/// letters have already used, so that:
///  - facts already written about are left out of the next request,
///  - those details are named to the model as off limits, and
///  - a new letter that brings one back anyway is caught and written again.
public enum LetterMemory {
    /// The specific words of a text ("chocolate", "glass", "garden"), reduced to a
    /// simple stem and keyed to the first form seen, so it can be named back as written.
    public static func details(in text: String) -> [String: String] {
        var detailsByStem: [String: String] = [:]
        let lower = straightApostrophes(text.lowercased())
        for raw in lower.split(whereSeparator: { !$0.isLetter && $0 != "'" }) {
            let word = withoutContraction(String(raw))
            guard word.count >= 4, !generic.contains(word) else { continue }
            let wordStem = stem(word)
            guard wordStem.count >= 3, !generic.contains(wordStem) else { continue }
            if detailsByStem[wordStem] == nil { detailsByStem[wordStem] = word }
        }
        return detailsByStem
    }

    /// "didn't" → "did", "they're" → "they", "garden's" → "garden": the word a contraction
    /// or possessive is built on, so "wouldn't" is read as "would" (an ordinary word) and
    /// never as a detail of its own.
    static func withoutContraction(_ raw: String) -> String {
        var word = raw.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
        for ending in ["n't", "'re", "'ve", "'ll", "'d", "'s", "'m"] where word.hasSuffix(ending) {
            word.removeLast(ending.count)
            break
        }
        return word.replacingOccurrences(of: "'", with: "")
    }

    static func stem(_ word: String) -> String {
        if word.hasSuffix("ies"), word.count > 4 { return String(word.dropLast(3)) + "y" }
        if word.hasSuffix("sses") { return String(word.dropLast(2)) }
        if word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us"), !word.hasSuffix("is"), word.count > 4 { return String(word.dropLast()) }
        return word
    }

    public struct Review: Equatable, Sendable {
        /// Facts (by index in the list given) that earlier letters have already written about.
        public var usedFacts: Set<Int> = []
        /// Details never to bring up again, as they were written (most telling first).
        public var offLimits: [String] = []
        /// The same, as stems, for checking a new letter.
        public var offLimitStems: Set<String> = []
    }

    /// Reads every earlier letter.
    /// - A fact counts as written about when a letter used one of its longer words
    ///   ("chocolate", "glasses") or two of its words.
    /// - Off limits: every detail of what Smith knows about them (facts, the day's
    ///   summary) that a letter has used, and any other detail that has come up in
    ///   two letters or more (a motif the letters invented and kept returning to).
    /// - What they wrote today is never off limits: a reply should answer it.
    public static func review(letters: [String], facts: [String], context: String?, theirMessage: String?) -> Review {
        // The closing ("Yours," and the name signed) is on every letter: never a detail
        let perLetter = letters.map { details(in: splitClosing($0).body) }
        var seen: [String: Int] = [:]          // stem → how many letters used it
        var surface: [String: String] = [:]
        for letterDetails in perLetter {
            for (wordStem, written) in letterDetails { seen[wordStem, default: 0] += 1; if surface[wordStem] == nil { surface[wordStem] = written } }
        }
        let allowed = Set(details(in: theirMessage ?? "").keys)

        var review = Review()
        var fromContext = Set<String>()
        for (factIndex, fact) in facts.enumerated() {
            let words = details(in: fact)
            fromContext.formUnion(words.keys)
            let hits = words.keys.filter { seen[$0] != nil }
            if hits.contains(where: { $0.count >= 5 }) || hits.count >= 2 { review.usedFacts.insert(factIndex) }
        }
        fromContext.formUnion(details(in: context ?? "").keys)

        let used = seen.keys.filter { fromContext.contains($0) || seen[$0, default: 0] >= 2 }
        let ranked = used.filter { !allowed.contains($0) }
            .sorted { firstStem, secondStem in (fromContext.contains(firstStem) ? 1 : 0, seen[firstStem, default: 0], secondStem) > (fromContext.contains(secondStem) ? 1 : 0, seen[secondStem, default: 0], firstStem) }
            .prefix(maxOffLimits)
        review.offLimitStems = Set(ranked)
        review.offLimits = ranked.map { surface[$0] ?? $0 }
        return review
    }

    /// Off-limits details a new letter brought back anyway, as written in it.
    public static func repeats(in letter: String, review: Review) -> [String] {
        details(in: splitClosing(letter).body).filter { review.offLimitStems.contains($0.key) }.map(\.value).sorted()
    }

    /// Kept to a size that reads as a list, not a wall.
    static let maxOffLimits = 40

    /// Words every letter is made of, which say nothing particular about anyone.
    /// Only words of four letters or more reach this list (shorter ones are skipped anyway).
    static let generic = Set<String>(genericWords)
    static let genericWords: [String] = [
        // function words
        "that", "this", "these", "those", "with", "from", "into", "onto", "upon", "about", "above", "after", "again",
        "against", "along", "among", "around", "because", "been", "before", "being", "below", "between", "both", "could",
        "does", "doing", "down", "during", "each", "even", "ever", "every", "have", "having", "here", "how", "just",
        "like", "more", "most", "much", "must", "never", "only", "other", "ours", "over", "same", "should", "since",
        "some", "such", "than", "their", "theirs", "them", "then", "there", "they", "thing", "things", "though",
        "through", "till", "today", "tonight", "tomorrow", "until", "very", "want", "wanted", "were", "what", "when",
        "where", "which", "while", "will", "with", "within", "without", "would", "your", "yours", "yourself",
        "mine", "myself", "still", "also", "already", "almost", "always", "anything", "everything", "nothing",
        "something", "someone", "anyone", "everyone", "somehow", "somewhere", "maybe", "perhaps", "really", "quite",
        "rather", "enough", "another", "whatever", "whenever", "wherever", "once", "twice", "well", "away", "back",
        "else", "less", "least", "many", "next", "last", "first", "long", "little", "small", "big", "great", "good",
        "best", "better", "kind", "sort", "part", "whole", "half", "way", "ways", "time", "times", "moment", "moments",
        "make", "makes", "made", "making", "take", "takes", "took", "taken", "give", "gives", "gave", "given", "keep",
        "keeps", "kept", "come", "comes", "came", "coming", "goes", "going", "gone", "went", "know", "knows", "knew",
        "known", "think", "thinks", "thought", "thoughts", "thinking", "feel", "feels", "felt", "feeling", "feelings",
        "find", "found", "look", "looks", "looked", "looking", "seem", "seems", "seemed", "tell", "tells", "told",
        "said", "says", "saying", "hear", "heard", "hope", "hoped", "hopes", "wish", "wished", "wishes", "need",
        "needs", "needed", "mean", "means", "meant", "let's", "lets", "can't", "don't", "won't", "isn't", "it's",
        "i'm", "i've", "i'd", "i'll", "you're", "you've", "you'd", "you'll", "that's", "there's", "here's", "what's",
        "dont", "cant", "wont", "isnt", "youre", "youve", "youd", "youll", "thats", "theres", "heres", "whats",
        "ive", "ill", "id", "im",
        // what any letter is made of
        "love", "loved", "loves", "loving", "lovely", "dear", "dearest", "darling", "sweet", "sweetheart", "honey",
        "heart", "hearts", "soul", "yours", "always", "forever", "truly", "deeply", "letter", "letters", "write",
        "writing", "wrote", "written", "words", "word", "smile", "smiles", "smiling", "laugh", "laughs", "laughter",
        "eyes", "hand", "hands", "voice", "face", "arms", "life", "lives", "world", "days", "night", "nights",
        "morning", "mornings", "evening", "evenings", "afternoon", "week", "weeks", "year", "years", "home",
        "light", "together", "remember", "wonder", "wondering", "beautiful", "warm", "warmth", "quiet", "gentle",
        "soft", "close", "near", "nearer", "miss", "missing", "missed", "glad", "happy", "happiness", "joy", "sure",
        "real", "simple", "ordinary", "small", "tiny", "endless", "everyday", "favourite", "favorite", "special",
        "precious", "wonderful", "perfect", "lucky", "grateful", "thank", "thanks", "adore", "cherish", "treasure",
        "together", "with", "always", "yours", "thing", "person", "people", "kiss", "kisses", "hold", "holding",
        // ordinary words any writing uses, which are nobody's particular detail
        "able", "across", "actually", "ahead", "alone", "although", "anyway", "anywhere", "apart", "aside", "asked",
        "asking", "became", "become", "becomes", "began", "begin", "begins", "behind", "believe", "believed", "beside",
        "besides", "beyond", "bring", "brings", "brought", "call", "called", "calls", "cannot", "care", "cared",
        "cares", "carry", "carried", "catch", "caught", "certain", "certainly", "change", "changed", "changes",
        "clear", "clearly", "completely", "course", "different", "done", "doubt", "early", "easy", "either", "entire",
        "entirely", "especially", "exactly", "except", "fact", "fall", "fell", "fast", "fine", "finally", "follow",
        "forget", "forgot", "forgotten", "forward", "full", "further", "gets", "getting", "gotten", "happen",
        "happened", "happens", "hard", "hardly", "held", "help", "helped", "helps", "high", "however", "idea",
        "important", "indeed", "inside", "instead", "itself", "large", "late", "later", "lately", "leave", "leaves",
        "left", "likely", "live", "lived", "living", "longer", "lost", "mind", "minute", "minutes", "mostly", "move",
        "moved", "name", "nearly", "neither", "notice", "noticed", "often", "okay", "open", "others", "otherwise",
        "ourselves", "outside", "past", "place", "places", "please", "point", "possible", "probably", "question",
        "quick", "quickly", "reason", "reasons", "rest", "right", "round", "second", "seen", "sense", "several",
        "shall", "short", "show", "showed", "shown", "side", "simply", "slow", "slowly", "sometimes", "soon", "sorry",
        "sound", "sounds", "stand", "start", "started", "stay", "stayed", "stop", "stopped", "stuff", "suddenly",
        "suppose", "talk", "talked", "talking", "themselves", "therefore", "thus", "toward", "towards", "tried",
        "tries", "true", "truth", "trying", "turn", "turned", "turns", "under", "understand", "understood", "unless",
        "usual", "usually", "wait", "waited", "waiting", "whether", "whom", "whose", "wide", "wrong", "yesterday",
        "young", "hour", "hours", "month", "months", "matter", "matters", "three", "four", "five", "seven", "eight",
        "nine", "hundred", "thousand", "bring", "sent", "send", "sending", "read", "reading", "work", "worked",
        "working", "works", "used", "using", "tend", "kind", "kinds", "lots", "plenty", "couple", "none", "nobody",
        "everybody", "somebody", "anybody", "nowhere", "everywhere", "about", "above", "happens", "ready", "busy",
        "whole", "sure", "surely", "exactly", "simply", "barely", "merely", "mostly", "partly", "fully", "truly",
    ]
}
