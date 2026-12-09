import Foundation

/// Words and phrases Smith never says. Chronicles' `BANNED_PHRASES`
/// (client/src/utils/chatStyle.ts) plus the ones added for Smith.
/// The persona prompt asks the model to avoid them; `PhraseGuard` is the
/// safety net that catches any that slip through before a reply is shown or spoken.
public enum BannedPhrases {
    /// Copied from Chronicles.
    public static let chronicles: [String] = [
        "got it", "ha", "haha", "hahaha", "my bad", "gotcha", "I got it", "nah", "yeah", "noted",
        "understood", "I hear you", "still here", "I am available", "I am here", "I'm here",
        "fair enough", "okay, okay", "I know, I know", "ok, ok", "right back at you", "fair",
        "you're right", "my apologies", "apologies", "that is real", "that's real",
        "the loss is real", "sit with", "just be here", "I'm here for you", "lovely", "wonderful",
        "there it is", "there she is", "I'm rooting for yyou",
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
        // Longest first so "I'm here for you" wins over "I'm here", "hahaha" over "ha".
        self.ordered = phrases
            .sorted { $0.count > $1.count }
            .compactMap { p in (try? NSRegularExpression(pattern: Self.pattern(for: p), options: [.caseInsensitive])).map { (p, $0) } }
    }

    /// The banned phrases used in `text` (lower-cased, unique). Text in `code` spans is ignored.
    public func findBanned(in text: String) -> [String] {
        let prose = Self.prose(of: text)
        let range = NSRange(prose.startIndex..., in: prose)
        var found: [String] = []
        for (phrase, re) in ordered where re.firstMatch(in: prose, range: range) != nil {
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
        var s = text
        for (_, re) in ordered {
            guard clause else {
                s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
                continue
            }
            let ns = NSMutableString(string: s)
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
                var start = m.range.location, end = m.range.location + m.range.length
                while start > 0, !Self.clauseEnds.contains(ns.character(at: start - 1)) { start -= 1 }
                while end < ns.length, !Self.clauseEnds.contains(ns.character(at: end)) { end += 1 }
                ns.replaceCharacters(in: NSRange(location: start, length: end - start), with: "")
            }
            s = ns as String
        }
        return s
    }

    private func tidy(_ text: String) -> String {
        var s = text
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
            s = s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        s = Self.capitalizeSentenceStarts(s)
        return s.split(separator: "\n", omittingEmptySubsequences: false)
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

    static func capitalizeSentenceStarts(_ s: String) -> String {
        var out = ""
        var capitalizeNext = true
        var previous: Character? = nil
        for ch in s {
            if capitalizeNext, ch.isLetter {
                out.append(contentsOf: ch.uppercased())
                capitalizeNext = false
            } else {
                out.append(ch)
                if ch.isLetter || ch.isNumber { capitalizeNext = false }
            }
            if ch == "\n" { capitalizeNext = true }
            if ch.isWhitespace, let p = previous, ".!?".contains(p) { capitalizeNext = true }
            previous = ch
        }
        return out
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
        let ns = text as NSString
        var out = "", last = 0
        for m in pair.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let inner = ns.substring(with: m.range(at: 1))
            out += isCue(inner) ? cue(inner) : emphasis(inner)
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }
}
