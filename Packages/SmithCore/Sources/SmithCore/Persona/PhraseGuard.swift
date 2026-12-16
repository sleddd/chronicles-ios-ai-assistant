import Foundation
import Synchronization

/// Words and phrases Smith never says. Chronicles' `BANNED_PHRASES`
/// (client/src/utils/chatStyle.ts) plus the ones added for Smith.
/// `PhraseGuard` catches any that the model writes before a reply is shown or spoken.
public enum BannedPhrases {
    /// Copied from Chronicles.
    public static let chronicles: [String] = [
        "got it", "ha", "haha", "hahaha", "my bad", "gotcha", "I got it", "nah", "yeah", "noted",
        "understood", "I hear you", "still here", "I am available", "I am here", "I'm here",
        "fair enough", "okay, okay", "I know, I know", "ok, ok", "right back at you", "fair",
        "you're right", "my apologies", "apologies", "that is real", "that's real",
        "the loss is real", "sit with", "just be here", "I'm here for you", "lovely", "wonderful",
        "there it is", "there she is", "I'm rooting for you",
    ]

    /// Smith's own additions.
    public static let smith: [String] = [
        // Grading praise
        "you should be proud",
        "good job", "great job", "well done", "you've got this", "you got this", "good for you",
        "look at you", "I'm impressed you",
        // Announcing presence
        "I'm right here", "here I am", "there you are", "look who's here", "welcome back",
        "I'm here whenever", "I am here for you", "glad you dropped by",
        // Therapy-speak
        "that sounds hard", "that sounds tough", "that sounds rough", "sounded rough", "sounds rough",
        "it sounds like you're feeling", "it sounds like you are feeling", "it's okay to feel",
        "it is okay to feel", "your feelings are valid", "hold space", "be gentle with yourself",
        "I'm glad you're talking to me", "I'm glad you reached out",
        // Wellness language: telling them what is real, valid or what matters (they know)
        "that's real", "that is real", "that's so real", "that's very real", "it's real", "it is real", "so real",
        "the pain is real", "the struggle is real", "your feelings are real", "your pain is real", "feels real",
        "not nothing", "that matters", "that really matters", "that does matter", "this matters", "it matters to you",
        "that means something", "that counts", "that counts for something", "that's valid", "that is valid",
        "completely valid", "totally valid", "makes sense that you", "makes total sense", "of course you feel",
        "no small thing", "not a small thing", "that's a lot to carry", "that's a lot to hold", "that's a lot to deal with",
        "that's heavy", "that is heavy", "that's a lot", "carrying a lot", "be kind to yourself",
        // Putting it off instead of supporting
        "we can talk about that", "we can talk about it",
        // Slang and filler
        "lol", "got you", "what's up", "drop it on me", "crushing it", "heads up",
        // Words they've asked never to hear
        "ledger",
        // Terms of endearment: never, anywhere (the ones that can't mean anything else)
        "my love", "my darling", "darling", "sweetheart", "sweetie", "babe", "my dear", "dearest", "beloved",
        // Flattery and platitudes: never, anywhere
        "you're amazing", "you are amazing", "you're incredible", "you are incredible", "you deserve the world",
        "you deserve everything", "you are enough", "you're enough", "stronger than you know",
        "everything happens for a reason", "this too shall pass", "brighter days", "one day at a time",
        "light at the end of the tunnel", "silver lining", "it'll all work out", "it will all work out",
    ]

    public static let all: [String] = {
        var seen = Set<String>()
        return (chronicles + smith).filter { seen.insert($0.lowercased()).inserted }
    }()
}

public struct PhraseGuard: Sendable {
    public let phrases: [String]
    private let ordered: [(phrase: String, regex: NSRegularExpression)]

    public init(phrases: [String] = BannedPhrases.all) {
        self.phrases = phrases
        self.ordered = Self.compiled(phrases)
    }

    /// Each phrase list's expressions, compiled once and shared: a guard is made for every
    /// turn and letter, and compiling a hundred expressions each time is wasted work.
    private static let compiledByPhrases = Mutex<[[String]: [(phrase: String, regex: NSRegularExpression)]]>([:])

    /// The most phrase lists kept compiled at once.
    private static let maxCachedLists = 8

    private static func compiled(_ phrases: [String]) -> [(phrase: String, regex: NSRegularExpression)] {
        if let known = compiledByPhrases.withLock({ cache in cache[phrases] }) { return known }
        // Longest first so "I'm here for you" wins over "I'm here", "hahaha" over "ha".
        let ordered = phrases
            .sorted { firstPhrase, secondPhrase in firstPhrase.count > secondPhrase.count }
            .compactMap { phrase in
                (try? NSRegularExpression(pattern: pattern(for: phrase), options: [.caseInsensitive])).map { regex in (phrase: phrase, regex: regex) }
            }
        compiledByPhrases.withLock { cache in
            // A list changes only when they edit it in Settings: the old ones are let go, never piled up
            if cache.count >= maxCachedLists { cache.removeAll() }
            cache[phrases] = ordered
        }
        return ordered
    }

    /// The banned phrases used in `text` (lower-cased, unique). Text in `code` spans is ignored.
    public func findBanned(in text: String) -> [String] {
        let prose = Self.prose(of: text)
        let range = NSRange(prose.startIndex..., in: prose)
        var found: [String] = []
        for (phrase, regex) in ordered where regex.firstMatch(in: prose, range: range) != nil {
            let key = phrase.lowercased()
            if !found.contains(key) { found.append(key) }
        }
        return found
    }

    /// Removes banned phrases and tidies the leftovers. A reply streams out sentence by
    /// sentence, so this is how one is kept out of the chat; a letter, written whole, is
    /// drafted again instead (see the letter writer).
    ///
    /// A phrase goes with the clause it sits in (up to the nearest comma, dash or sentence end):
    /// taking out only the word leaves a hole ("the soundtrack — lovely choice" would read
    /// "the soundtrack — choice"). If that would leave nothing at all: with `dropEmpty`, nothing
    /// is what's left (a streamed sentence is then just not said); otherwise only the phrase goes.
    public func scrub(_ text: String, dropEmpty: Bool = false) -> String {
        let byClause = tidy(removing(text, clause: true))
        return byClause.isEmpty && !dropEmpty ? tidy(removing(text, clause: false)) : byClause
    }

    private static let clauseEnds = Set(".!?;:,—–\n".unicodeScalars.map { unichar($0.value) })

    private func removing(_ text: String, clause: Bool) -> String {
        var scrubbed = text
        for (_, regex) in ordered {
            guard clause else {
                scrubbed = regex.stringByReplacingMatches(in: scrubbed, range: NSRange(scrubbed.startIndex..., in: scrubbed), withTemplate: "")
                continue
            }
            let mutableText = NSMutableString(string: scrubbed)
            for match in regex.matches(in: scrubbed, range: NSRange(location: 0, length: mutableText.length)).reversed() {
                var start = match.range.location, end = match.range.location + match.range.length
                while start > 0, !Self.clauseEnds.contains(mutableText.character(at: start - 1)) { start -= 1 }
                while end < mutableText.length, !Self.clauseEnds.contains(mutableText.character(at: end)) { end += 1 }
                // The clause opened a sentence: a joining word left after it ("…, and the report is done")
                // goes too, so what's left starts as a sentence
                if Self.opensSentence(mutableText, at: start), end < mutableText.length,
                   let joined = Self.joiningWordEnd(mutableText, after: end) { end = joined }
                mutableText.replaceCharacters(in: NSRange(location: start, length: end - start), with: "")
            }
            scrubbed = mutableText as String
        }
        return scrubbed
    }

    /// Whether `location` starts a sentence: the text's start, or after a sentence's end and spaces.
    private static func opensSentence(_ text: NSMutableString, at location: Int) -> Bool {
        var index = location - 1
        while index >= 0, let scalar = UnicodeScalar(text.character(at: index)), CharacterSet.whitespaces.contains(scalar) { index -= 1 }
        guard index >= 0 else { return true }
        return ".!?\n".utf16.contains(text.character(at: index))
    }

    /// Past a comma or dash and a joining word ("and", "but", "so", "yet") right after `location`:
    /// where the rest of the sentence starts; nil when there's no such word.
    private static func joiningWordEnd(_ text: NSMutableString, after location: Int) -> Int? {
        let rest = text.substring(from: location) as NSString
        let match = (try? NSRegularExpression(pattern: #"^[,;:—–]\s*(and|but|so|yet)\b\s*"#, options: .caseInsensitive))?
            .firstMatch(in: rest as String, range: NSRange(location: 0, length: rest.length))
        return match.map { location + $0.range.length }
    }

    private func tidy(_ text: String) -> String {
        var tidied = text
        let tidy: [(String, String)] = [
            (#"(?m)^[ \t]*[,;:—–-]+[ \t]*"#, ""),
            (#"([.!?])[ \t]*[,;:—–-]+[ \t]*"#, "$1 "),
            (#"[ \t]+([,.!?;:])"#, "$1"),
            (#"([,;:—])\s*([.!?])"#, "$2"),
            // A clause taken out from between two marks leaves both ("Simpler:, and"): the later one stays
            (#"[,;:—–][ \t]*(?=[,;:—–])"#, ""),
            // Taking out a mark above can leave a space in front of the one that follows ("Hi —." → "Hi .")
            (#"[ \t]+([,.!?;:])"#, "$1"),
            (#"(?m)^[ \t]*[.!?]+[ \t]*"#, ""),
            (#"[ \t]{2,}"#, " "),
        ]
        for (pattern, template) in tidy {
            tidied = tidied.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        tidied = Self.capitalizeSentenceStarts(tidied)
        return tidied.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) }
            .joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func pattern(for phrase: String) -> String {
        // A phrase typed with a curly apostrophe (smart punctuation) is the same phrase
        var body = NSRegularExpression.escapedPattern(for: phrase.replacingOccurrences(of: "[’‘]", with: "'", options: .regularExpression))
        body = body.replacingOccurrences(of: "'", with: "['’]")
        body = body.replacingOccurrences(of: #"\s+"#, with: #"\\s+"#, options: .regularExpression)
        body = body.replacingOccurrences(of: ",", with: #",\s*"#)
        return #"(?<![\w'’])"# + body + #"(?![\w'’])"#
    }

    static func prose(of text: String) -> String {
        text.replacingOccurrences(of: "`[^`]*`", with: " ", options: .regularExpression)
    }

    static func capitalizeSentenceStarts(_ text: String) -> String {
        var capitalized = ""
        var capitalizeNext = true
        var previous: Character? = nil
        for character in text {
            if capitalizeNext, character.isLetter {
                capitalized.append(contentsOf: character.uppercased())
                capitalizeNext = false
            } else {
                capitalized.append(character)
                if character.isLetter || character.isNumber { capitalizeNext = false }
            }
            if character == "\n" { capitalizeNext = true }
            if character.isWhitespace, let previousCharacter = previous, ".!?".contains(previousCharacter) { capitalizeNext = true }
            previous = character
        }
        return capitalized
    }
}

/// The only heart Sam uses is the red one. Whatever heart of another colour the model writes
/// (orange, yellow, green, blue, purple, black, white, brown, pink, grey, or one of the pink
/// decorated ones) is changed to the red heart before a reply is shown, so no other is ever seen.
public enum Hearts {
    public static let red = "\u{2764}\u{FE0F}"

    /// Hearts of another colour, and the pink decorated ones (sparkling, growing, beating,
    /// revolving, two hearts, with arrow, with ribbon, heart decoration).
    static let others: Set<Character> = [
        "🧡", "💛", "💚", "💙", "💜", "🖤", "🤍", "🤎", "🩷", "🩵", "🩶",
        "💖", "💗", "💓", "💞", "💕", "💘", "💝", "💟",
    ]

    /// `text` with every heart of another colour made the red one.
    public static func onlyRed(_ text: String) -> String {
        guard text.contains(where: { others.contains($0) }) else { return text }
        return String(text.flatMap { character in others.contains(character) ? Array(red) : [character] })
    }
}

/// Text in asterisks is one of two things: a voice cue (*laughs*, *warmly*, *whispers*), which
/// a voice performs and the screen leaves out, or emphasis (*keep*, *so* good), whose words
/// are part of the sentence and must stay. Told apart by the words.
public enum Asterisks {
    /// Words a cue starts with: a sound, a tone of voice, or a gesture.
    static let cueStarts = [
        "laugh", "chuckl", "giggl", "sigh", "gasp", "smil", "grin", "wink", "nod", "shrug", "smirk", "wince", "beam",
        "pause", "clears", "whisper", "warm", "soft", "gentl", "excit", "curious", "amus", "teas", "deadpan", "sarcas",
        "playful", "wry", "dry", "quiet", "cheer", "grumbl", "exasperat", "hum", "yawn", "snort", "cough", "groan",
        "breath", "sniff", "lean", "raises", "rolls", "tilts", "frown", "scoff", "mutter", "murmur", "blink", "stretch",
        "snicker", "hesitat", "thought", "sheepish", "mock", "dramatic", "fond", "light", "brightly", "happily", "sadly",
    ]

    /// Whether the words inside a pair of asterisks are a voice cue rather than emphasis.
    public static func isCue(_ inner: String) -> Bool {
        let first = inner.trimmingCharacters(in: .whitespaces).lowercased()
            .split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? ""
        return !first.isEmpty && cueStarts.contains { first.hasPrefix($0) }
    }

    static let pair = try! NSRegularExpression(pattern: #"\*([^*\n]{1,40})\*"#)

    /// Each *…* in the text: cues replaced by `cue(inner)`, emphasis by `emphasis(inner)`.
    public static func map(_ text: String, cue: (String) -> String, emphasis: (String) -> String) -> String {
        let nsText = text as NSString
        var mapped = "", last = 0
        for match in pair.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            mapped += nsText.substring(with: NSRange(location: last, length: match.range.location - last))
            let inner = nsText.substring(with: match.range(at: 1))
            mapped += isCue(inner) ? cue(inner) : emphasis(inner)
            last = match.range.location + match.range.length
        }
        return mapped + nsText.substring(from: last)
    }
}
