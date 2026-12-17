import Foundation

/// When they're down, Sam's reply is held and read before it's shown. A reply that hedges its hope,
/// makes their life sound small, or cheers them on from the sidelines is written again with what
/// went wrong named (nothing is cut out of it). The owner's decision, 16 December 2026: the rule
/// alone didn't hold.
public enum LiftCheck {
    /// Each fault with the reason given for the rewrite.
    static let faults: [(reason: String, regex: NSRegularExpression)] = [
        ("hedged its hope (said it wasn't a promise, that no one can see the future, that they don't have to believe it, "
            + "that it won't happen overnight, or that they're still allowed to hope)",
         #"\b(not|isn't|is not|no|never) (a )?promise\b|\bnone of (this|that|it|these) (is|are) (a )?promises?\b|\bcan('t|not) promise\b|\b(can't|cannot|can not|don't|do not) (see|know|predict) (into |what )?(the )?future\b|\bno one (can|knows)\b|\byou don't have to (believe|solve|fix|figure)\b|\b(isn't|is not|not) asking you to\b|\bovernight\b|\b(still )?allowed to (hope|reach|want|dream|believe)\b|\bi (won't|will not|'m not going to) pretend\b|\bthere may be\b|\bmight not\b"#),
        ("made their life or their hope small (ordinary, quiet, one small thing, a little opening, one more day)",
         #"\b(ordinary|quiet|quietly|mundane|humble|unremarkable)\b|\bone (small|little|tiny)\b|\b(small|little|tiny) (thing|things|piece|opening|openings|step|steps|win|wins|moment|moments|good news)\b|\ba little (less|more|opening|bit)\b|\bone more day\b|\bbaby steps\b"#),
        ("put the wish at a distance or closed it with a maybe (\"I hope there's…\", \"that's still in play\") instead of " +
            "wishing it straight to them (\"I wish you would have…\", \"You deserve…\", \"I hope you get…\")",
         #"\bi hope (there's|there is|there will be|it's|it is|it will|that there)\b|\bstill (in play|possible|within reach|out there|on the table|open to you|ahead of you)\b"#),
        ("talked about them from the sidelines (betting on them, rooting or cheering for them, believing in them, proud of them)",
         #"\b(betting|bet) on you\b|\brooting for you\b|\bcheering (for )?you( on)?\b|\bin your corner\b|\bi believe in you\b|\bproud of you\b|\byou('ve)? got this\b"#),
    ].map { reason, pattern in (reason, try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])) }

    /// What is wrong with a reply, each reason once; empty when it's fine.
    public static func faults(in reply: String) -> [String] {
        let text = reply.replacingOccurrences(of: "[’‘]", with: "'", options: .regularExpression)
        let range = NSRange(text.startIndex..., in: text)
        return faults.filter { $0.regex.firstMatch(in: text, range: range) != nil }.map(\.reason)
    }

    /// Added to the instructions for the rewrite.
    public static func rewriteNote(_ found: [String]) -> String {
        "An earlier draft of this reply was thrown away because it " + found.joined(separator: "; ") + ". Write a completely new "
            + "reply that does none of that: a pep talk, saying straight to them what you wish for them (\"I wish you would have…\"), what they deserve and what you hope they get or achieve "
            + "in their life, as an equal (the people in it, "
            + "what they enjoy and look forward to, what they care about, not only work), with energy, in the selected "
            + "voice."
    }

    /// What a message asking for a lift is about: tomorrow, getting up, a reason or the will to keep
    /// going, or a hard time.
    static let liftTopics = try! NSRegularExpression(pattern: #"\b(tomorrow|tonight|wake|waking|get up|getting up|reason to|reasons to|motivat\w*|keep going|carry on|look forward|hope|hopeless|give up|giving up|hard|rough|tough|bad day|bad week|struggl\w*|stuck|exhausted|tired of|can't|cannot|overwhelm\w*|stress\w*|anxious|worried|worry|sad|lonely|alone|depress\w*|lost|scared|afraid|miserable|awful|terrible)\b"#,
                                                     options: .caseInsensitive)

    /// Whether a reply is held and read before it's shown: they seem down at all, or what they said
    /// asks for a lift. (A reply that streams can't be written again once it's showing.)
    public static func applies(message: String, mood: PersonMood?) -> Bool {
        if let mood, mood.isDown || mood.pleasure < 0 { return true }
        let text = message.replacingOccurrences(of: "[’‘]", with: "'", options: .regularExpression)
        return liftTopics.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// The most rewrites before the best draft is shown anyway.
    public static let maxRewrites = 2
}
