import Foundation

// What a letter must never have, checked on the device before a draft is kept: a term of
// endearment, "dear", a greeting, flattery, a platitude, more than one question, their name.

extension LetterMemory {
    /// Each fault with the reason given to the model when a draft has it. (Their name and
    /// a greeting are checked in `faults(in:theirName:)`. What a letter is about is not
    /// checked here: that is their letter rules, read by `LetterRules`.)
    ///
    /// Read against the letter with its apostrophes made straight, so "you’re" and "you're"
    /// are the same. A word that is also an ordinary word ("love", "heart", "beautiful")
    /// counts only where it is said to them, set off by a comma or opening a sentence:
    /// "Goodnight, love." is one; "what I feel is love." and "my heart aches" are not.
    static let faults: [(reason: String, regex: NSRegularExpression)] = [
        ("used the word dear, or opened with a greeting", #"\bdear(est|ly)?\b"#),
        // "my love," / ", my heart." said to them
        ("used a term of endearment", #"(?:^|(?<=[,.!?;:—–]\s)|(?<=\n))my (love|heart|sweet|angel|baby|honey|girl|boy|queen|king|treasure|sunshine|one and only)\s*(?:[,.!?;:—–]|$)"#),
        // ", love." / ", beautiful!" closing a sentence, and "Honey, …" opening one
        ("used a term of endearment", #"(?<=,\s)(baby|honey|sugar|angel|gorgeous|beautiful|handsome|love|sweet pea)\s*(?:[.!?]|$)|(?:^|(?<=[.!?]\s)|(?<=\n))(baby|honey|sugar|angel|love|sweet pea),"#),
        // The ones that can't mean anything else, wherever they are
        ("used a term of endearment", #"\b(darling|sweetheart|sweetie|babe|beloved)\b|\bmy (dear|dearest)\b"#),
        ("flattered them", #"\byou('re| are)( (so|such|truly|simply|just|really|absolutely))? (an? )?(amazing|incredible|beautiful|gorgeous|stunning|perfect|wonderful|extraordinary|remarkable|brilliant|special|magnificent|radiant|enough|everything)\b"#),
        ("flattered them", #"\byou deserve (the world|everything|the best|all the|so much)\b|\b(smartest|kindest|most beautiful|most amazing|most incredible|most wonderful) (person|woman|man|soul)\b"#),
        ("used a platitude", #"\b(everything happens for a reason|this too shall pass|brighter days|better days|one day at a time|light at the end of the tunnel|silver lining|it('ll| will) all (work out|be okay|be fine|be alright)|everything will (be|work out)( okay| fine| alright)?|stronger than you know|meant to be|you('ve)? got this|(something|good things?|great things?|the best) (is|are) (coming|ahead|yet to come)|when one door closes)\b"#),
    ].map { ($0.0, try! NSRegularExpression(pattern: $0.1, options: [.caseInsensitive, .anchorsMatchLines])) }

    /// Curly apostrophes made straight, so one pattern reads both.
    static func straightApostrophes(_ s: String) -> String {
        s.replacingOccurrences(of: "[’‘]", with: "'", options: .regularExpression)
    }

    /// The letter split into its body and its closing: the short lines at the very end
    /// ("All my love," and the name). The closing is theirs to keep loving, so the checks
    /// for terms of endearment and banned phrases read only the body.
    public static func splitClosing(_ letter: String) -> (body: String, closing: String) {
        var lines = letter.components(separatedBy: "\n")
        var tail: [String] = []
        var kept = 0
        while let last = lines.last {
            let t = last.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { tail.insert(lines.removeLast(), at: 0); continue }
            // A closing line is short and isn't a sentence of the letter
            let words = t.split(whereSeparator: \.isWhitespace).count
            guard kept < 3, words <= 6, !t.hasSuffix("?") else { break }
            if words > 1, t.hasSuffix("."), !t.hasSuffix("..") { break }
            tail.insert(lines.removeLast(), at: 0)
            kept += 1
        }
        // A one-line letter has no closing to set aside
        guard kept > 0, lines.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return (letter, "") }
        return (lines.joined(separator: "\n"), tail.joined(separator: "\n"))
    }

    /// The faults in a draft, plus their name if it appears. Each reason once.
    public static func faults(in letter: String, theirName: String?) -> [String] {
        let full = letter
        let letter = straightApostrophes(splitClosing(full).body)
        let range = NSRange(letter.startIndex..., in: letter)
        var out: [String] = []
        for (reason, re) in faults where re.firstMatch(in: letter, range: range) != nil && !out.contains(reason) { out.append(reason) }
        // A letter, not an interview
        if letter.filter({ $0 == "?" }).count > 1 { out.append("asked more than one question") }
        if greeting(in: letter) != nil && !out.contains("used the word dear, or opened with a greeting") {
            out.append("opened with a greeting")
        }
        // Their name is never anywhere, the closing included
        if nameParts(theirName).contains(where: { !nameUses(of: $0, in: full).isEmpty }) { out.append("used their name") }
        return out
    }

    // MARK: their name

    static func nameParts(_ name: String?) -> [String] {
        (name ?? "").split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { $0.count >= 2 }
    }

    /// Names that are also ordinary words. For these, the word opening a sentence ("Will you
    /// come?", "Hope is a thing") or naming a month or season ("in May") is the word, not them.
    static let namesThatAreWords: Set<String> = [
        "will", "hope", "may", "grace", "joy", "rose", "mark", "summer", "autumn", "winter", "april", "june", "august",
        "faith", "dawn", "sunny", "bill", "frank", "pat", "sue", "rob", "art", "jack", "ray", "drew", "chase", "hunter",
        "lily", "ivy", "violet", "daisy", "iris", "pearl", "ruby", "amber", "olive", "robin", "river", "sky", "skye",
        "rain", "storm", "heather", "holly", "jasmine", "penny", "patience", "charity", "destiny", "harmony", "melody",
        "star", "crystal", "angel", "christian", "sage", "reed", "lance", "miles", "wade", "cliff", "dale", "glen",
        "brook", "lane", "page", "carol", "bob", "don", "gene", "guy", "harry", "josh", "nick", "dean", "earl", "duke",
        "king", "prince", "major", "rich", "victor", "norm", "chuck", "skip", "buck", "ward", "wren", "lark", "bell",
        "belle", "eve", "mae", "honey", "candy", "ginger", "pepper", "basil", "rusty", "sandy", "misty", "stormy",
        "sterling", "forest", "forrest", "heaven", "trinity", "justice", "blue", "gray", "grey", "brown", "green",
        "white", "black", "young", "long", "love", "bliss", "merry", "happy", "precious", "serenity", "liberty",
    ]
    static let beforeAMonthOrSeason = try! NSRegularExpression(
        pattern: #"\b(in|of|last|next|this|since|until|till|by|every|early|late|mid|during|before|after|from|through)\s+$"#, options: [.caseInsensitive])

    /// Where their name is used in a letter. Read as a name: with its capital, as they
    /// write it. A lowercase "will" or "hope" is the ordinary word, whatever they are called.
    static func nameUses(of part: String, in letter: String) -> [NSRange] {
        let written = part.prefix(1).uppercased() + part.dropFirst()
        guard let re = try? NSRegularExpression(pattern: "\\b\(NSRegularExpression.escapedPattern(for: written))\\b") else { return [] }
        let ns = letter as NSString
        let all = re.matches(in: letter, range: NSRange(location: 0, length: ns.length)).map(\.range)
        guard namesThatAreWords.contains(part.lowercased()) else { return all }
        return all.filter { r in
            let after = NSMaxRange(r) < ns.length ? ns.substring(with: NSRange(location: NSMaxRange(r), length: 1)) : ""
            // Opening a sentence, it is their name only when called out ("Will, …")
            if opensSentence(ns, at: r.location) { return after == "," }
            let before = ns.substring(to: r.location)
            return beforeAMonthOrSeason.firstMatch(in: before, range: NSRange(location: 0, length: (before as NSString).length)) == nil
        }
    }

    /// At the very start, at the start of a line, or straight after a sentence's end.
    static func opensSentence(_ s: NSString, at i: Int) -> Bool {
        guard i > 0 else { return true }
        let prev = s.substring(with: NSRange(location: i - 1, length: 1))
        if prev == "\n" { return true }
        guard i > 1, prev == " " || prev == "\t" else { return false }
        return ".!?".contains(s.substring(with: NSRange(location: i - 2, length: 1)))
    }

    static let asideBefore = try! NSRegularExpression(pattern: #",[ \t]*$"#)
    static let asideAfter = try! NSRegularExpression(pattern: #"^(?=[,.!?;:]|\s*$)"#)
    static let commaAfter = try! NSRegularExpression(pattern: #"^,[ \t]*"#)

    /// Their name taken out, whatever else: dropped where it is an aside ("…, Name." or
    /// "Name, …"), otherwise "you". Never a term of endearment in its place.
    public static func withoutName(_ letter: String, theirName: String?) -> String {
        var s = letter
        for part in nameParts(theirName) {
            let text = NSMutableString(string: s)
            // From the end, so the places found earlier in the text stay where they were
            for r in nameUses(of: part, in: s).reversed() {
                let before = text.substring(to: r.location) as NSString
                let after = text.substring(from: NSMaxRange(r)) as NSString
                if let comma = asideBefore.firstMatch(in: before as String, range: NSRange(location: 0, length: before.length)),
                   asideAfter.firstMatch(in: after as String, range: NSRange(location: 0, length: after.length)) != nil {
                    // "…, Name." → "…."
                    text.deleteCharacters(in: NSRange(location: comma.range.location, length: NSMaxRange(r) - comma.range.location))
                } else if opensSentence(text, at: r.location),
                          let comma = commaAfter.firstMatch(in: after as String, range: NSRange(location: 0, length: after.length)) {
                    // "Name, …" opening a sentence or a line
                    text.deleteCharacters(in: NSRange(location: r.location, length: r.length + comma.range.length))
                } else {
                    text.replaceCharacters(in: r, with: "you")
                }
            }
            s = text as String
        }
        return s
    }

    // MARK: greeting

    /// A greeting at the top of a letter: a short opening line of its own ending in a
    /// comma, colon or dash ("My love,", "Darling —"), or "Dear …," / "Dearest …," run
    /// into the first sentence. Letters have none: they start with their first sentence.
    static let greetingLine = try! NSRegularExpression(
        pattern: #"\A\s*(?:[^\s.!?,:;—–-]+[ \t]+){0,5}[^\s.!?,:;—–-]+[ \t]*[,:—–-]+[ \t]*\n\s*"#)
    static let greetingInline = try! NSRegularExpression(
        pattern: #"\A\s*(?:my[ \t]+)?(?:dear(?:est)?|darling|beloved|sweetheart)\b[^,.!?\n]{0,40},[ \t]*"#, options: [.caseInsensitive])

    static func greeting(in letter: String) -> NSRange? {
        let range = NSRange(letter.startIndex..., in: letter)
        for re in [greetingLine, greetingInline] {
            if let m = re.firstMatch(in: letter, range: range) { return m.range }
        }
        return nil
    }

    /// The greeting taken off, whatever else: the letter starts with its first sentence.
    public static func withoutGreeting(_ letter: String) -> String {
        guard let found = greeting(in: letter), let range = Range(found, in: letter) else { return letter }
        let rest = String(letter[range.upperBound...])
        guard let first = rest.first, !rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return letter }
        return first.uppercased() + rest.dropFirst()
    }
}
