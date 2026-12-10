import Foundation

/// Their letter rules, checked on every draft. A rule written in their own words
/// ("don't mention ships", "always a little longing") can't be caught by a word
/// list, so a short second read checks the draft against each rule; a draft that
/// breaks one is written again with the broken rules named.
public enum LetterRules {
    /// The instructions for the check. It only judges; it never rewrites.
    public static let checkerPrompt = """
        You check a letter against a list of numbered rules its reader set. Judge each rule fairly and literally: \
        a rule is broken only when the letter clearly goes against it. A rule about what to leave out is broken by \
        any mention of that thing, in any words. A rule asking for something (a feeling, a tone) is broken when the \
        letter as a whole doesn't have it. Answer only with which rules are broken, each with a few words on where.
        """

    public static let schema: JSONValue = ["type": "object", "properties": [
        "broken": ["type": "array", "items": ["type": "object", "properties": [
            "rule": ["type": "integer"],
            "where": ["type": "string"],
        ], "required": ["rule", "where"], "additionalProperties": false]],
    ], "required": ["broken"], "additionalProperties": false]

    /// The rules, numbered, and the letter.
    public static func checkMessage(letter: String, rules: [String]) -> String {
        "Rules:\n" + rules.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
            + "\n\nThe letter:\n\"\"\"\n\(letter)\n\"\"\""
    }

    public static func checkRequest(letter: String, rules: [String], model: ClaudeModel) -> ClaudeRequest {
        var ruleCheckRequest = ClaudeRequest(model: model, maxTokens: 2000, effort: "low", system: [SystemBlock(checkerPrompt)],
                              messages: [["role": "user", "content": .string(checkMessage(letter: letter, rules: rules))]],
                              jsonSchema: schema)
        // A check Smith runs for itself: a declined one is never counted against them
        ruleCheckRequest.countsRefusals = false
        return ruleCheckRequest
    }

    /// The broken rules as reasons for a rewrite ("broke the rule \"…\" (where)"). Only
    /// rules that are on the list; anything unreadable counts as nothing broken.
    public static func broken(in answer: String, rules: [String]) -> [String] {
        guard let response = try? JSONValue.parse(Data(answer.utf8)) else { return [] }
        var seen = Set<Int>()
        return (response["broken"]?.array ?? []).compactMap { brokenRule in
            guard let ruleNumber = brokenRule["rule"]?.int, rules.indices.contains(ruleNumber - 1), seen.insert(ruleNumber).inserted else { return nil }
            let whereBroken = (brokenRule["where"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(160)
            return "broke the rule \"\(rules[ruleNumber - 1])\"" + (whereBroken.isEmpty ? "" : " (\(whereBroken))")
        }
    }
}

extension LetterMemory {
    /// A letter that opens with a fact or someone else's story instead of with the two
    /// of you ("In 1923…", "Did you know…", "Rilke once wrote…").
    public static func triviaOpening(in letter: String) -> Bool {
        let start = String(letter.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        let range = NSRange(start.startIndex..., in: start)
        return triviaOpenings.contains { $0.firstMatch(in: start, range: range) != nil }
    }

    static let ownOpeners = "I|You|We|He|She|They|My|Your|Our|This|That|These|Those|There|It|When|Some|Every|Today|Tonight|Last|Since|After|Before|If|All|Yesterday|Tomorrow|What|Who|Why|How|Where|Nobody|Everybody|Everyone|Someone|Somebody|No|Nothing|Something|Everything|Once|Then|Now|Here|Earlier|Later|And|But|So|Still|Maybe|Sometimes|Always|Never"

    static let triviaOpenings: [NSRegularExpression] = [
        // A year, a century, a date in history
        #"\A(?:in|by|back in|around)\s+(?:the\s+(?:year\s+)?)?\d{3,4}s?\b"#,
        #"\A(?:in|during)\s+the\s+(?:\w+\s+)?(?:century|centuries|middle ages|1\d{3}s|victorian|renaissance)\b"#,
        #"\A(?:on this day|centuries ago|long ago|once upon a time|years ago,? (?:a|an|the|some)\b|throughout history|historically)\b"#,
        // A fact handed over
        #"\A(?:did you know|fun fact|here'?s a (?:fun )?fact|apparently|scientists|researchers|studies|according to|legend has it|they say that)\b"#,
        #"\Athere(?:'s| is| was)\s+an?\s+(?:\w+\s+)?(?:word|story|legend|myth|theory|saying|study|fact|tradition|custom)\b"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) } + [
        // Someone else's story: capitalised names doing something ("Rilke once wrote", "Marie Curie kept",
        // "The Romans believed"). Case matters here, so "The night you said" isn't one.
        // None of the capitalised words may be the two of you or an ordinary sentence opener
        // ("Yesterday I called", "What I said", "Nobody said" are not someone else's story).
        try! NSRegularExpression(pattern: #"\A(?:(?!(?:"# + ownOpeners + #")\b)[A-Z][\w'’.-]*\s+){1,3}(?:once\s+|famously\s+)?(?:wrote|said|believed|kept|spent|built|painted|discovered|carried|invented|claimed|sailed|used to|described|called|insisted)\b"#),
    ]
}
