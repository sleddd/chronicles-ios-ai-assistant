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
    ].map { reason, pattern in (reason, try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines])) }

    /// Curly apostrophes made straight, so one pattern reads both.
    static func straightApostrophes(_ text: String) -> String {
        text.replacingOccurrences(of: "[’‘]", with: "'", options: .regularExpression)
    }

    /// The letter split into its body and its closing: the short lines at the very end
    /// ("All my love," and the name). The closing is theirs to keep loving, so the checks
    /// for terms of endearment and banned phrases read only the body.
    public static func splitClosing(_ letter: String) -> (body: String, closing: String) {
        var lines = letter.components(separatedBy: "\n")
        var tail: [String] = []
        var kept = 0
        while let last = lines.last {
            let trimmedLine = last.trimmingCharacters(in: .whitespaces)
            if trimmedLine.isEmpty { tail.insert(lines.removeLast(), at: 0); continue }
            // A closing line is short and isn't a sentence of the letter
            let words = trimmedLine.split(whereSeparator: \.isWhitespace).count
            guard kept < 3, words <= 6, !trimmedLine.hasSuffix("?") else { break }
            if words > 1, trimmedLine.hasSuffix("."), !trimmedLine.hasSuffix("..") { break }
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
        var reasons: [String] = []
        for (reason, pattern) in faults where pattern.firstMatch(in: letter, range: range) != nil && !reasons.contains(reason) { reasons.append(reason) }
        // A letter, not an interview
        if letter.filter({ $0 == "?" }).count > 1 { reasons.append("asked more than one question") }
        if greeting(in: letter) != nil && !reasons.contains("used the word dear, or opened with a greeting") {
            reasons.append("opened with a greeting")
        }
        // Their name is never anywhere, the closing included
        if nameParts(theirName).contains(where: { !nameUses(of: $0, in: full).isEmpty }) { reasons.append("used their name") }
        return reasons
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
        guard let namePattern = try? NSRegularExpression(pattern: "\\b\(NSRegularExpression.escapedPattern(for: written))\\b") else { return [] }
        let letterText = letter as NSString
        let all = namePattern.matches(in: letter, range: NSRange(location: 0, length: letterText.length)).map(\.range)
        guard namesThatAreWords.contains(part.lowercased()) else { return all }
        return all.filter { nameRange in
            let after = NSMaxRange(nameRange) < letterText.length ? letterText.substring(with: NSRange(location: NSMaxRange(nameRange), length: 1)) : ""
            // Opening a sentence, it is their name only when called out ("Will, …")
            if opensSentence(letterText, at: nameRange.location) { return after == "," }
            let before = letterText.substring(to: nameRange.location)
            return beforeAMonthOrSeason.firstMatch(in: before, range: NSRange(location: 0, length: (before as NSString).length)) == nil
        }
    }

    /// At the very start, at the start of a line, or straight after a sentence's end.
    static func opensSentence(_ text: NSString, at location: Int) -> Bool {
        guard location > 0 else { return true }
        let previousCharacter = text.substring(with: NSRange(location: location - 1, length: 1))
        if previousCharacter == "\n" { return true }
        guard location > 1, previousCharacter == " " || previousCharacter == "\t" else { return false }
        return ".!?".contains(text.substring(with: NSRange(location: location - 2, length: 1)))
    }

    static let asideBefore = try! NSRegularExpression(pattern: #",[ \t]*$"#)
    static let asideAfter = try! NSRegularExpression(pattern: #"^(?=[,.!?;:]|\s*$)"#)
    static let commaAfter = try! NSRegularExpression(pattern: #"^,[ \t]*"#)

    /// Their name taken out, whatever else: dropped where it is an aside ("…, Name." or
    /// "Name, …"), otherwise "you". Never a term of endearment in its place.
    public static func withoutName(_ letter: String, theirName: String?) -> String {
        var editedLetter = letter
        for part in nameParts(theirName) {
            let text = NSMutableString(string: editedLetter)
            // From the end, so the places found earlier in the text stay where they were
            for nameRange in nameUses(of: part, in: editedLetter).reversed() {
                let before = text.substring(to: nameRange.location) as NSString
                let after = text.substring(from: NSMaxRange(nameRange)) as NSString
                if let comma = asideBefore.firstMatch(in: before as String, range: NSRange(location: 0, length: before.length)),
                   asideAfter.firstMatch(in: after as String, range: NSRange(location: 0, length: after.length)) != nil {
                    // "…, Name." → "…."
                    text.deleteCharacters(in: NSRange(location: comma.range.location, length: NSMaxRange(nameRange) - comma.range.location))
                } else if opensSentence(text, at: nameRange.location),
                          let comma = commaAfter.firstMatch(in: after as String, range: NSRange(location: 0, length: after.length)) {
                    // "Name, …" opening a sentence or a line
                    text.deleteCharacters(in: NSRange(location: nameRange.location, length: nameRange.length + comma.range.length))
                } else {
                    text.replaceCharacters(in: nameRange, with: "you")
                }
            }
            editedLetter = text as String
        }
        return editedLetter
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
        for pattern in [greetingLine, greetingInline] {
            if let match = pattern.firstMatch(in: letter, range: range) { return match.range }
        }
        return nil
    }

    /// Whether a character is an emoji (a picture, not a digit or mark that only can be drawn as one).
    static func isEmoji(_ character: Character) -> Bool {
        let scalars = character.unicodeScalars
        if scalars.contains(where: { $0.properties.isEmojiPresentation }) { return true }
        // A text symbol asked to be drawn as a picture (❤ + U+FE0F), or built from several (flags, keycaps)
        return scalars.contains { $0.properties.isEmoji } && scalars.contains { $0.value == 0xFE0F || $0.value == 0x20E3 }
    }

    /// Every emoji taken out, whatever else: a letter is words only. The space an emoji left
    /// behind (two in a row, or one before a full stop or at a line's end) goes with it.
    public static func withoutEmoji(_ letter: String) -> String {
        guard letter.contains(where: isEmoji) else { return letter }
        return String(letter.filter { !isEmoji($0) })
            .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[ \t]+([,.!?;:])"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)[ \t]+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)^[ \t]+"#, with: "", options: .regularExpression)
    }

    /// The greeting taken off, whatever else: the letter starts with its first sentence.
    public static func withoutGreeting(_ letter: String) -> String {
        guard let found = greeting(in: letter), let range = Range(found, in: letter) else { return letter }
        let rest = String(letter[range.upperBound...])
        guard let first = rest.first, !rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return letter }
        return first.uppercased() + rest.dropFirst()
    }
}
