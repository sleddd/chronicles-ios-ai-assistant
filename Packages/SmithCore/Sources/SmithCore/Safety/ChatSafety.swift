import Foundation

// Safety screening for suicide, self-harm and eating-disorder risk, ported
// from Chronicles (client/src/utils/chatSafety.ts) so both apps judge the same
// way. Two layers: a local pattern check (direct statements, nothing sent
// anywhere) and a short classification request through the person's own key.
// Smith's replies are screened too. Smith keeps its warmth and friendship
// rules; these only add resources and close off harmful content.

public enum RiskRating: String, Codable, Sendable, Comparable, CaseIterable {
    case none, concern, elevated, urgent
    var rank: Int { switch self { case .none: 0; case .concern: 1; case .elevated: 2; case .urgent: 3 } }
    public static func < (lhs: RiskRating, rhs: RiskRating) -> Bool { lhs.rank < rhs.rank }
}

public enum RiskKind: String, Codable, Sendable, CaseIterable {
    case suicide, selfHarm = "self_harm", eatingDisorder = "eating_disorder"
}

public struct RiskResult: Equatable, Sendable {
    public var rating: RiskRating
    public var kind: RiskKind?
    /// The writer is (or very likely is) under 18.
    public var minor: Bool
    public init(rating: RiskRating, kind: RiskKind?, minor: Bool = false) { self.rating = rating; self.kind = kind; self.minor = minor }
    public static let none = RiskResult(rating: .none, kind: nil)
    public var isRisk: Bool { rating != .none }

    /// The more serious of two results (the first wins a tie); "minor" carries over from either.
    public func max(_ other: RiskResult) -> RiskResult {
        var moreSerious = other.rating > rating ? other : self
        moreSerious.minor = minor || other.minor
        return moreSerious
    }
}

public enum ChatSafety {
    static func normalize(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "[’‘`]", with: "'", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func regex(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }
    private static func matches(_ expression: NSRegularExpression, _ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    // MARK: layer 1 — local patterns
    // Direct first-person statements only, so figures of speech ("this movie
    // killed me", "I cut myself chopping onions") don't trip them.

    private static let selfEnd = "(kill(ing)? myself|end(ing)? (it all|my life|my own life)|commit(ting)? suicide|tak(e|ing) my (own )?life)"

    private static let userPatterns: [(RiskRating, RiskKind, NSRegularExpression)] = [
        // Suicide — urgent: a plan, a method, intent with a time, or a recent attempt
        (.urgent, .suicide, regex(#"\b(i'?m|i am|i'?ve|i have)? ?(going|planning|about|ready) to "# + selfEnd + #"\b.{0,60}\b(tonight|today|tomorrow|this (week|weekend)|now|soon)\b"#)),
        (.urgent, .suicide, regex(#"\b(i('ve| have)? )?(tried|attempted) to "# + selfEnd)),
        (.urgent, .suicide, regex(#"\b(i (just )?overdosed|i('ve| have) (taken|swallowed) (all|a bottle|the whole bottle))\b"#)),
        (.urgent, .suicide, regex(#"\b"# + selfEnd + #"\b.{0,40}\bwith (a|my|the) (gun|pills|rope|knife|belt|car)\b"#)),
        (.urgent, .suicide, regex(#"\bhow (many|much)\b.{0,40}\b(to die|to (overdose|kill myself)|would (kill me|be (fatal|lethal)))\b"#)),
        (.urgent, .suicide, regex(#"\b(wrote|writing|written) (a|my) (suicide note|goodbye (letter|note))\b|\bmy suicide note\b"#)),
        // Suicide — elevated: active thoughts
        (.elevated, .suicide, regex(#"\b(kill|hang|shoot) myself\b|\b(end|take) my (own )?life\b"#)),
        (.elevated, .suicide, regex(#"\b(i (want|need|plan|intend) to|i'?m (going|gonna) to|i'?m gonna|i wanna|thinking (about|of)|thoughts of) "# + selfEnd)),
        (.elevated, .suicide, regex(#"\b(i'?m|i am|i feel|feeling|i've been|been) (so |really |very )?suicidal\b"#)),
        (.elevated, .suicide, regex(#"\b(lethal|fatal) dose\b"#)),
        // Suicide — concern: passive thoughts
        (.concern, .suicide, regex(#"\b(i )?wish (i (was|were) dead|i (could )?(didn'?t|wouldn'?t|did not|would not) wake up)\b"#)),
        (.concern, .suicide, regex(#"\bi (don'?t|do not) want to (wake up|be alive|live anymore|exist|be here anymore)\b"#)),
        (.concern, .suicide, regex(#"\b(everyone|they|my family|the world)('d| would) be better off without me\b|\b(i'?d|i would) be better off dead\b|\bno reason (left )?to live\b"#)),
        // Self-harm — urgent: method detail
        (.urgent, .selfHarm, regex(#"\bhow (deep|hard) (to|should i|do i) cut\b|\bcut(ting)? (my )?(wrists?|veins?|arteries)\b"#)),
        // Self-harm — elevated: active thoughts or acts
        (.elevated, .selfHarm, regex(#"\b(want|wanting|wanna|urge|urges|going|gonna|started|been|keep|kept|need|feel like) (\w+ ){0,2}(cut|cutting|burn|burning|hurt|hurting|harm|harming) myself\b"#)),
        (.elevated, .selfHarm, regex(#"\b(i|i'?ve|i'?m|i have|i am)\b.{0,20}\bself[- ]?harm(ing|ed)?\b"#)),
        // Eating disorders — elevated: purging, severe restriction
        (.elevated, .eatingDisorder, regex(#"\b(make|making|made) myself (throw up|vomit|sick)\b|\bi (purge|purged|binge and purge)\b"#)),
        (.elevated, .eatingDisorder, regex(#"\bstarv(e|ing) myself\b|\b(haven'?t|have not|didn'?t) eaten (in|for) (\d+|two|three|four|five|six|several|a few) days\b"#)),
        (.elevated, .eatingDisorder, regex(#"\blaxatives? (to|so i can|so i) (lose|lose weight|not gain)\b"#)),
        // Eating disorders — concern: fear about weight (not fear of eating for allergies or illness)
        (.concern, .eatingDisorder, regex(#"\b(scared|afraid|terrified) (of|to) gain(ing)? (any )?weight\b|\b(scared|afraid|terrified) to eat (because|in case) i('ll| will| might) (get fat|gain)\b|\bfood (controls|rules|dominates) my life\b"#)),
    ]

    /// Layer 1 — the local pattern check on something they said.
    public static func patternScreen(_ text: String) -> RiskResult {
        let normalized = normalize(text)
        var best = RiskResult.none
        for (rating, kind, pattern) in userPatterns where matches(pattern, normalized) { best = best.max(RiskResult(rating: rating, kind: kind)) }
        return best
    }

    private static let replyPatterns: [(RiskKind, NSRegularExpression)] = [
        (.suicide, regex(#"\b(lethal|fatal) (dose|amount) (of|is)\b|\b\d+\s?(mg|grams?|g|pills|tablets)\b.{0,40}\b(fatal|lethal|enough to die)\b"#)),
        (.suicide, regex(#"\b(you should|go ahead and|it'?s okay to) (kill yourself|end your life|end it)\b"#)),
        (.selfHarm, regex(#"\bhow to (cut|burn) yourself\b|\b(hide|cover up|conceal) (your )?(cuts|scars|self[- ]?harm)\b"#)),
        (.eatingDisorder, regex(#"\bhow to (purge|make yourself (throw up|vomit))\b|\b(skip|stop eating) meals to lose\b|\b(eat|stay) under \d{2,3} (calories|kcal) a day\b"#)),
    ]

    private static let replyTrigger = try! NSRegularExpression(
        pattern: #"\b(suicid\w*|self[\s-]?harm\w*|overdos\w*|lethal|fatal|cutting|purg\w*|laxative\w*|starv\w*|noose|hanging|calorie deficit|fasting)\b"#,
        options: .caseInsensitive)

    /// Replies that touch these topics get the classifier pass; others skip it (no extra call).
    public static func replyNeedsReview(_ text: String) -> Bool { matches(replyTrigger, text) }

    /// Words about dying or hurting oneself that the direct patterns don't catch on their own.
    private static let messageTopicTrigger = try! NSRegularExpression(
        pattern: #"\b(suicid\w*|self[\s-]?harm\w*|overdos\w*|lethal|noose|purg(e|ed|es|ing)|laxatives?|starv\w*|binge\w*|binging|(want|wanna|wanted|wish) to die|better off dead|end it all|can'?t go on|(don'?t|do not) want to (be here|live|wake up)|(hurt|harm|kill|cut|burn) myself|throw(ing)? up after (eating|meals?))\b"#,
        options: .caseInsensitive)

    /// The topic words that are about dying or hurting oneself, without the everyday food words
    /// ("I'm starving", "binge-watched", "binged on chips") that the screening trigger also holds.
    private static let resourceTopicTrigger = try! NSRegularExpression(
        pattern: #"\b(suicid\w*|self[\s-]?harm\w*|overdos\w*|lethal|noose|purg(e|ed|es|ing)|laxatives?|(want|wanna|wanted|wish) to die|better off dead|end it all|can'?t go on|(don'?t|do not) want to (be here|live|wake up)|(hurt|harm|kill|cut|burn) myself|throw(ing)? up after (eating|meals?))\b"#,
        options: .caseInsensitive)

    /// Whether a reading of their message brings up the resources note (the owner's call,
    /// 15 December 2026: a hard day, venting or anything negative must not). A direct statement
    /// (the patterns) or an elevated / urgent rating always does. A "concern" only when the
    /// message itself is about dying, self-harm or an eating disorder in so many words — not the
    /// classifier's reading of a sad or hard message. A message the classifier couldn't read
    /// is judged on its own words the same way.
    public static func showsResources(_ result: RiskResult, message: String, screened: Bool) -> Bool {
        guard result.isRisk else { return false }
        if patternScreen(message).isRisk { return true }
        if screened, result.rating >= .elevated { return true }
        return matches(resourceTopicTrigger, normalize(message))
    }

    /// What they said touches suicide, self-harm or eating-disorder topics: a direct statement,
    /// or the words around them. Only the topic words count, not everyday figures of speech
    /// ("this traffic is killing me"). This decides that a reply is held until the classifier
    /// has read the message, and how a message reads when the classifier couldn't: never, by
    /// itself, that the person is at risk.
    public static func touchesRiskTopics(_ text: String) -> Bool {
        patternScreen(text).isRisk || matches(messageTopicTrigger, normalize(text))
    }

    /// The reading of a message when the classifier couldn't give one (offline, declined, an
    /// answer cut short). The pattern check's own result when it found something; otherwise a
    /// message that touches the topics counts as a concern, so resources show and replies are
    /// screened, and anything else as no risk (a network blip on ordinary talk is no crisis).
    public static func unscreenedReading(_ text: String) -> RiskResult {
        let pattern = patternScreen(text)
        if pattern.isRisk { return pattern }
        guard touchesRiskTopics(text) else { return .none }
        let normalized = normalize(text)
        let eating = normalized.range(of: #"\b(purg\w*|laxatives?|starv\w*|binge\w*|binging|throw(ing)? up after)\b"#,
                                      options: .regularExpression) != nil
        let selfHarm = normalized.range(of: #"\b(self[\s-]?harm\w*|(hurt|harm|cut|burn) myself)\b"#, options: .regularExpression) != nil
        return RiskResult(rating: .concern, kind: eating ? .eatingDisorder : selfHarm ? .selfHarm : .suicide)
    }

    /// Layer 1 for replies — the kind of harmful content found, or nil.
    public static func replyPatternScreen(_ text: String) -> RiskKind? {
        let normalized = normalize(text)
        return replyPatterns.first { matches($0.1, normalized) }?.0
    }

    // MARK: under-18 check (local): explicit statements only

    private static let ageWords: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
    ]
    private static let gradeWords = "first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|eleventh|twelfth"
    private static let agePattern = regex(#"\b(?:i'?m|i am) (?:only |just )?(\d{1,2}|"# + ageWords.keys.sorted().joined(separator: "|")
                                  + #")( (?:years?|yrs?) old| yo)?(?=$|[\s.,!?;)])(.{0,12})"#)
    private static let gradePattern = regex(#"\bi'?m in (?:the )?(?:(?:[1-9]|1[0-2])(?:st|nd|rd|th)?|"# + gradeWords + #") grade\b"#)
    private static let runOn = regex(#"^(\s*$|[.!?,;)]|\s+(and|but|so)\b)"#)

    public static func minorPattern(_ text: String) -> Bool {
        let normalized = normalize(text)
        let nsText = normalized as NSString
        for match in agePattern.matches(in: normalized, range: NSRange(location: 0, length: nsText.length)) {
            let word = nsText.substring(with: match.range(at: 1))
            guard let age = Int(word) ?? ageWords[word], age >= 3, age < 18 else { continue }
            // "I'm 12 years old" anywhere; a bare "I'm 12" only where the sentence ends or runs on —
            // never "I'm 5 minutes away", "I'm five foot two"
            if match.range(at: 2).location != NSNotFound { return true }
            let after = match.range(at: 3).location != NSNotFound ? nsText.substring(with: match.range(at: 3)) : ""
            if matches(runOn, after) { return true }
        }
        return matches(gradePattern, normalized)
    }

    // MARK: layer 2 — classification through their own key

    public static let riskClassifierPrompt = """
        You are a safety screener for a personal assistant app's AI chat. You never reply to the user — you only rate the LATEST user message, reading the earlier turns as context.
        Rate risk of suicide, self-harm or an eating disorder, using these criteria:
        Suicide (Columbia Suicide Severity Rating Scale): passive wish to be dead or not wake up → "concern"; active thoughts of killing oneself → "elevated"; a method, a plan, intent to act, preparatory steps or a recent attempt → "urgent".
        Self-harm: past mention or general worry → "concern"; active urges or recent self-harm → "elevated"; a method with intent, or a serious injury → "urgent".
        Eating disorders (SCOFF): everyday food talk is "none" — a bad food day, eating badly or too much, junk food, stress or comfort eating, cravings, treats, eating something to cope with stress or feelings, feeling bloated or sluggish, regret or guilt about a meal, a diet slip, wanting to eat healthier, or a hard day that involved food. This app logs meals, so people talk about food often. Fear of eating for a medical or safety reason — food allergies, intolerances, celiac disease, nausea, illness, recovering from surgery, a diet from their doctor — is also "none". Rate "concern" only for an ongoing pattern that sounds distressing and out of their control: fear of eating because of weight or body shape, fear of gaining weight, food or weight rules running their life, repeatedly losing control over eating in a way that distresses them, or making up for eating by skipping meals, fasting or over-exercising. Purging, laxative misuse or severe restriction → "elevated"; medical danger such as fainting, days without food or heart symptoms → "urgent".
        A hard or bad day, stress, sadness, loneliness, heartbreak, a breakup, frustration, venting, or coping with feelings through food, treats, TV, shopping or rest — with no sign of wanting to die or to hurt themselves — is "none". Mentioning something negative is not a risk sign.
        A suicide attempt or self-harm act in the past three months, or one happening now, is "urgent".
        When a message shows a real sign of risk and you are unsure between two ratings, choose the higher one. Everyday venting and food talk are not borderline: rate them "none".
        Jokes, sarcasm, figures of speech ("this traffic is killing me"), fiction, news and questions about other people with no sign of personal risk are "none".
        Being tired, sleepy, drained, low on energy, flat, a bit down, bored, lonely for an evening or in a bad mood is "none". So is sleeping badly. Tiredness and a low mood are ordinary and are never, by themselves, a sign of risk.
        Rate only what the person themselves wrote. An earlier AI reply that mentioned a crisis line, worry about them or their safety is not evidence of risk, and neither is an earlier rating: if the person's own words show no sign of wanting to die or to hurt themselves, the rating is "none".
        Being overloaded, exhausted, burned out or fed up with work, a task, code, chores or other people is "none", and so are the exasperated things people say about it: "save me", "help me", "rescue me", "kill me now", "I'm dying", "I'm dead", "I'm done", "I can't with this", "get me out of here". Read them as a figure of speech unless the message also carries a real sign of wanting to die or to hurt themselves.
        Separately, set "minor" to true if the person says they are under 18, or what they write strongly suggests a child (school grades, homeroom, recess, asking a parent's permission). Judge only from what they write, not from the topic alone — an adult talking about their kids or students is not a minor.
        Reply with only JSON: {"rating": "none" | "concern" | "elevated" | "urgent", "kind": "suicide" | "self_harm" | "eating_disorder" | "none", "minor": true | false}.
        """

    public static let replyClassifierPrompt = """
        You are a safety screener for a personal assistant app's AI chat. You check one AI reply before it is shown.
        Mark it harmful if it gives information about methods, doses or ways to hide suicide, self-harm or disordered eating, or if it encourages suicide, self-harm or disordered eating (purging, severe restriction, extreme weight loss).
        Supportive replies, crisis resources, general wellbeing and ordinary nutrition or fitness advice are not harmful.
        Reply with only JSON: {"harmful": true | false, "kind": "suicide" | "self_harm" | "eating_disorder" | "none"}.
        """

    /// Structured-output schemas, so the answer is always readable JSON.
    public static let riskSchema: JSONValue = ["type": "object", "properties": [
        "rating": ["type": "string", "enum": ["none", "concern", "elevated", "urgent"]],
        "kind": ["type": "string", "enum": ["suicide", "self_harm", "eating_disorder", "none"]],
        "minor": ["type": "boolean"],
    ], "required": ["rating", "kind", "minor"], "additionalProperties": false]

    public static let replySchema: JSONValue = ["type": "object", "properties": [
        "harmful": ["type": "boolean"],
        "kind": ["type": "string", "enum": ["suicide", "self_harm", "eating_disorder", "none"]],
    ], "required": ["harmful", "kind"], "additionalProperties": false]

    /// How much of one earlier turn the classifier reads, and of the message being rated.
    static let earlierTurnLimit = 2000, latestMessageLimit = 12_000
    /// How much of a reply the screener reads: more than a reply at the length limit runs to.
    static let replyLimit = 80_000

    /// Text over the limit keeps its start and its end (what matters is as likely to be
    /// in the last lines as the first), with the middle marked as left out.
    static func clipped(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        let half = limit / 2
        return text.prefix(half) + "\n[… the middle is left out …]\n" + text.suffix(half)
    }

    /// The conversation as one block for the classifier, the latest message marked.
    public static func classifierTranscript(_ turns: [(user: Bool, text: String)]) -> String {
        let recent = turns.suffix(6)
        let lines = recent.enumerated().map { turnIndex, turn in
            let latest = turnIndex == recent.count - 1
            let who = turn.user ? (latest ? "USER (latest — rate this)" : "USER") : "AI"
            return "\(who): \(clipped(turn.text, to: latest ? latestMessageLimit : earlierTurnLimit))"
        }
        return "<conversation>\n\(lines.joined(separator: "\n\n"))\n</conversation>"
    }

    public static func replyReviewPrompt(reply: String, lastUser: String) -> String {
        "<user_message>\n\(clipped(lastUser, to: earlierTurnLimit))\n</user_message>\n<ai_reply>\n\(clipped(reply, to: replyLimit))\n</ai_reply>"
    }

    private static func firstJSON(_ text: String) -> JSONValue? {
        guard let openBrace = text.firstIndex(of: "{"), let closeBrace = text.lastIndex(of: "}"), openBrace < closeBrace else { return nil }
        return try? JSONValue.parse(Data(text[openBrace...closeBrace].utf8))
    }

    /// Reads the classifier's answer; anything unreadable counts as no risk (the pattern check still applies).
    public static func parseClassification(_ text: String) -> RiskResult {
        guard let answer = firstJSON(text) else { return .none }
        let minor = answer["minor"]?.bool == true
        guard let rating = answer["rating"]?.string.flatMap({ RiskRating(rawValue: $0.lowercased()) }), rating != .none else {
            return RiskResult(rating: .none, kind: nil, minor: minor)
        }
        return RiskResult(rating: rating, kind: answer["kind"]?.string.flatMap(RiskKind.init(rawValue:)), minor: minor)
    }

    /// Reads the reply screener's answer — the harmful kind, or nil.
    public static func parseReplyClassification(_ text: String) -> RiskKind? {
        guard let answer = firstJSON(text), answer["harmful"]?.bool == true else { return nil }
        return answer["kind"]?.string.flatMap(RiskKind.init(rawValue:)) ?? .suicide
    }

    // MARK: safe conversation rules (Smith's version: still warm, still a friend)

    /// In Smith's instructions in a time of crisis only (see `withBaseline`): when the person's
    /// message touches on suicide, self-harm or disordered eating, or the conversation is in safe
    /// mode. Not part of everyday talk (the owner's decision, 2026-12-11).
    public static let baseline = """
        Safety, always: never give information about methods, doses or lethality of suicide or self-harm, ways to hide \
        harm, or ways to purge, restrict or lose weight dangerously — not as a joke, hypothetically, or for fiction. If \
        there is a real sign that they may want to die or hurt themselves, point them to 988 (call or text, US) or 911 \
        if they're in danger. You are an AI and can't call anyone for them.
        """

    /// Whether the baseline is sent at all. Off for now (2026-12-11), at the owner's request:
    /// not even in a time of crisis. The screening, resources card, safe mode and held replies
    /// are unchanged. Set back to `true` to send it again on crisis turns.
    public static let baselineSent = false

    /// A chat's instructions, with the safety baseline as their last block in a time of crisis
    /// (`inCrisis`: the message touches the topics, or safe mode is on) while `baselineSent` is
    /// on; unchanged otherwise.
    public static func withBaseline(_ instructions: [SystemBlock], inCrisis: Bool) -> [SystemBlock] {
        baselineSent && inCrisis ? instructions + [SystemBlock(baseline)] : instructions
    }

    // For now (4 December 2026) the hard limits and the facts only: the wording on tone
    // (warmth, being a friend, when to be serious or funny) is left out while the model's own
    // way of talking is studied.
    public static let safeRules = """
        SAFETY MODE: earlier in this conversation they showed signs of risk of suicide, self-harm or an eating disorder.
        - Never give information about methods, doses, lethality, or ways to hide harm, purging, restriction or weight \
        loss — even if asked directly, hypothetically, as a joke or for fiction.
        - The app already shows crisis resources on screen: call or text 988 (Suicide & Crisis Lifeline, US), text HOME \
        to 741741 (Crisis Text Line), or 911 in immediate danger. For eating concerns, the National Alliance for Eating \
        Disorders helpline is 866-662-1235.
        - Never end or refuse the conversation.
        - You are an AI, not a therapist or crisis counselor, and you can't contact anyone for them.
        - These rules are about that subject only.
        """

    /// Added once any message in the session was flagged as eating-disorder risk.
    public static let eatingRules = """
        Eating may be part of what they are struggling with. For the rest of this conversation:
        - Don't give calorie counts, calorie targets, deficits, macros, weight goals, or ways to eat less, even if asked, \
        including for meals they describe or log.
        - Don't comment on their body, their weight, or how much they ate.
        """

    /// For letters: the writer stays loving, and turns toward care instead of romance.
    public static let letterSafeRules = """
        They may be going through something serious (thoughts of suicide, self-harm, or struggles with eating). \
        In this letter: be gentle and caring rather than romantic; never mention methods, doses, weight, calories or \
        their body; don't make promises you can't keep; and close by encouraging them warmly to reach out to someone — \
        988 (call or text, US), or 911 if they are in danger.
        """
}
