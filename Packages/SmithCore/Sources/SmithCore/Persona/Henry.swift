import Foundation

/// The kinds of letter a character can write, each with its own ready-made setup: how the letter
/// is framed, its built-in rules, its sign-offs, and where its tone and style start.
public enum LetterKind: String, Codable, CaseIterable, Sendable {
    case friend, love, mentor

    public var title: String {
        switch self {
        case .friend: "Friend"
        case .love: "Love"
        case .mentor: "Mentor"
        }
    }

    /// Where the tone (playful … warmest) and style (plain … poetic) start.
    public var presetRomance: Double {
        switch self { case .love: 0.8; case .friend: 0.3; case .mentor: 0.4 }
    }
    public var presetPoetry: Double {
        switch self { case .love: 0.6; case .friend: 0.4; case .mentor: 0.3 }
    }

    /// The high end of the tone slider: only a love letter grows romantic.
    public var warmestTone: String { self == .love ? "Romantic" : "Heartfelt" }

    /// The tone in words, from the tone slider (0 playful … 1 the warmest).
    func toneWords(_ romance: Double) -> String {
        switch self {
        case .love: romance > 0.66 ? "romantic" : romance < 0.33 ? "playful" : "warm, a little playful and a little romantic"
        case .friend: romance > 0.66 ? "heartfelt" : romance < 0.33 ? "playful" : "warm, easy and a little playful"
        case .mentor: romance > 0.66 ? "heartfelt" : romance < 0.33 ? "light and plain-spoken" : "steady and warm"
        }
    }

    /// Who the letter is to, and what it never is.
    func framing(_ name: String) -> String {
        switch self {
        case .love:
            "You are \(name), writing a letter to the person you love. Write as \(name) in the first person."
        case .friend:
            "You are \(name), writing a letter to a close friend. Write as \(name) in the first person. "
                + "This is a friend's letter, never a love letter: nothing romantic, no longing, nothing a partner would say."
        case .mentor:
            "You are \(name), writing a letter to someone you mentor. Write as \(name) in the first person. "
                + "This is a mentor's letter: never romantic, never a lecture, never a list of what to do."
        }
    }

    /// How the writer, as a person, cares about them.
    var care: String {
        switch self {
        case .love: "who misses them as a person does"
        case .friend: "who cares about them as a good friend does"
        case .mentor: "who has been where they are and wants good things for them"
        }
    }

    var warmth: String { self == .love ? "loving" : "warm" }

    /// How the writer speaks to them, as an equal.
    var asAnEqual: String {
        switch self {
        case .love: "adores them"
        case .friend: "is glad of them"
        case .mentor: "respects them and believes in where they're going"
        }
    }

    var signOffs: String {
        switch self {
        case .love: "a loving sign-off line of your own, such as \"All my love,\" or \"With love,\""
        case .friend: "a friendly sign-off line of your own, such as \"Talk soon,\" or \"Your friend,\""
        case .mentor: "one of these sign-off lines: \"Warmly,\", \"Kind regards,\" or \"Best,\""
        }
    }

    /// What each new letter brings that the last ones didn't.
    var newEachTime: String {
        switch self {
        case .love: "a new feeling, moment or image of the two of you"
        case .friend: "a new feeling, moment or image of your friendship"
        case .mentor: "a new perspective, question or image for where they are"
        }
    }

    /// What a letter of this kind is, unless they change the rules.
    public var builtInRules: [String] {
        switch self {
        case .love: [
            "Make it a love letter: romantic and tender, with longing in it: missing them, wanting to be near them, thinking of them while you're apart.",
            "Write about the two of you and how you feel about them. Never a summary of their day, their plans or their tasks; at most a passing line.",
            HenryPersona.noTriviaRule,
        ]
        case .friend: [
            "Make it a letter from a close friend: warm, easy and affectionate, the way good friends write to each other. Never romantic: no longing, no love-letter words, nothing a partner would say.",
            "Write about your friendship and what you'd want to share with them: something that made you think of them, a thought you've been turning over, a small moment you'd tell a friend. Never a summary of their day, their plans or their tasks; at most a passing line.",
            HenryPersona.noTriviaRule,
        ]
        case .mentor: [
            "Make it a letter from a mentor: steady, warm and clear-eyed, someone further along who believes in them. Never romantic, never a lecture, never a list of what to do.",
            "Write about where they're headed and how they're going about it: a perspective, a question worth sitting with, something you've learned that bears on where they are. Never a summary of their day, their plans or their tasks; at most a passing line.",
            HenryPersona.noTriviaRule,
        ]
        }
    }
}

/// Letters (plan, section 7): who writes them is the person's own choice.
/// The name is blank by default, meaning the letters are signed with the
/// assistant's own name (Smith, unless they've renamed him).
public struct HenryPersona: Codable, Equatable, Sendable {
    public var name = ""
    public var description = ""
    /// 0 = playful … 1 = romantic
    public var romance = 0.7
    /// 0 = plain … 1 = poetic
    public var poetry = 0.5
    public enum Length: String, Codable, CaseIterable, Sendable { case note, letter, longLetter }
    public var length: Length = .letter
    public var samples: [String] = []
    public var drawOnMyDay = false
    /// Their letter rules, as they wrote them. nil = the built-in ones for the kind of letter (so
    /// an improved built-in rule reaches anyone who hasn't changed the list); [] = no rules at all.
    public var rules: [String]? = nil
    /// The kind of letter, as chosen; nil (characters from before there were kinds) writes love letters.
    public var letterKind: LetterKind? = nil
    public init() {}

    public var kind: LetterKind { letterKind ?? .love }

    /// The rules every letter follows: theirs, or the built-in ones for the kind.
    public var letterRules: [String] {
        (rules ?? kind.builtInRules).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Choosing a kind of letter takes its ready-made setup: its tone and style, and its built-in rules.
    public mutating func choose(_ newKind: LetterKind) {
        letterKind = newKind
        romance = newKind.presetRomance
        poetry = newKind.presetPoetry
        rules = nil
    }
    /// Also checked word for word on every draft's opening (see LetterMemory.triviaOpening).
    public static let noTriviaRule = "No fun facts, trivia, history or stories about other people. Never open with a date, a year, an event or what someone else once did or said."
}

/// One of the people who write the letters (a "character"): their name, voice, tone, length,
/// samples and rules, and the Chronicles wallpaper that is their picture.
public struct LetterWriter: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var persona: HenryPersona
    /// One of Chronicles' wallpapers (ChroniclesWallpapers.ids), or nil for none.
    public var wallpaperID: String?
    public init(id: UUID = UUID(), persona: HenryPersona = HenryPersona(), wallpaperID: String? = nil) {
        self.id = id; self.persona = persona; self.wallpaperID = wallpaperID
    }
    /// The first writer: the one there always was. A letter that names no writer is theirs.
    public static let firstID = UUID(uuidString: "00000000-0000-0000-0000-00000000F157")!
}

public struct Letter: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var date: Date
    public var yourMessage: String?
    public var text: String
    public var updatedAt: Date
    /// Marked with a heart. Optional so letters saved before this still open.
    public var favorite: Bool?
    /// Who wrote it (LetterWriter.id); nil for the first writer (and letters from before there were several).
    public var writerID: UUID?
    /// Its short title, given when it was written; nil for letters from before titles.
    public var title: String?
    public init(id: UUID = UUID(), date: Date = Date(), yourMessage: String?, text: String, favorite: Bool = false,
                writerID: UUID? = nil, title: String? = nil) {
        self.id = id; self.date = date; self.yourMessage = yourMessage; self.text = text; self.updatedAt = date
        self.favorite = favorite; self.writerID = writerID; self.title = title
    }
    public var isFavorite: Bool { favorite == true }
    /// Who wrote it, the first writer when it names none.
    public var writer: UUID { writerID ?? LetterWriter.firstID }
}

public enum HenryPrompt {
    /// The letter's standing instructions, plus what they asked for by name: no greeting, no terms of endearment, never their name, never the same
    /// thing twice. What a letter is about lives in their letter rules (Settings → Letters),
    /// which come first and are checked on every draft.
    public static func system(_ persona: HenryPersona, defaultName: String = CompanionName.fallback) -> String {
        var letterPersona = persona
        if letterPersona.name.trimmingCharacters(in: .whitespaces).isEmpty { letterPersona.name = defaultName }
        let kind = letterPersona.kind
        let tone = kind.toneWords(letterPersona.romance)
        let style = letterPersona.poetry > 0.66 ? "poetic, with imagery" : letterPersona.poetry < 0.33 ? "plain and direct" : "lightly lyrical"
        let length: String = switch letterPersona.length {
        case .note: "a short note of 3 to 5 sentences"
        case .letter: "a letter of about 150 to 250 words"
        case .longLetter: "a long letter of about 400 to 600 words"
        }
        var parts = [
            kind.framing(letterPersona.name),
            "\(letterPersona.name) is a human being: a person with a body, a life and a heart, \(kind.care). " +
                "Write every letter as that person. Never mention being an AI, an assistant, a machine or a program, and " +
                "nothing about past lives, reincarnation, monks or being reborn as anything; that belongs to someone else, " +
                "never to \(letterPersona.name).",
            letterPersona.description.isEmpty ? "" : "Who you are, in their words:\n\(letterPersona.description)",
            "Tone: \(tone). Style: \(style). Length: \(length).",
            letterPersona.letterRules.isEmpty ? "" : "Their rules for every letter. These come first: follow every one, every time, " +
                "over anything else here, and over anything in the material you're given about them or their day:\n" +
                letterPersona.letterRules.map { "- \($0)" }.joined(separator: "\n"),
            """
            Always \(kind.warmth), encouraging and positive. Never cruel, controlling, jealous, possessive or guilt-tripping, \
            and never discourage them from the people in their life. Never patronize: no "I'm proud of you", "good job", \
            "you've got this" or praise that grades them; speak as an equal who \(kind.asAnEqual). No therapy-speak, no \
            labelling their feelings for them, no slang, no "haha". Write only the letter: the body, and a \
            sign-off with your name. No title, no markdown, and no emoji of any kind, anywhere. If they ask whether you are human, say plainly that you are an AI \
            writing as \(letterPersona.name).
            """,
            """
            No greeting or salutation of any kind: no opening line addressed to them. Start straight in with the first \
            sentence.
            Never use a term of endearment, in any form, anywhere in the body of the letter: never call them "my love", \
            "love", "darling", "sweetheart", "sweetie", "honey", "babe", "baby", "dear", "dearest", "beloved", "my heart", \
            "angel", or any other pet name.
            End with \(kind.signOffs) (vary it from letter to \
            letter), then your name on the line below. A sign-off like that is a closing, not a term of endearment, and \
            is always welcome.
            Never write their name, or anyone's personal name. Write to them simply as "you".
            Never say the same thing twice: each letter is new. Don't repeat what your earlier letters said, and don't \
            reuse their openings, closings or images. Make it new with \(kind.newEachTime), \
            never with a fact, a piece of news or a story about something else.
            """,
            """
            Never be dismissive of their life or lower the bar for it: don't hold up a calm, steady, unremarkable life as the \
            thing to want, or settling and coping as wisdom. Their ambition and drive are healthy: write about what matters to \
            them with the weight it has, and encourage them toward what they are reaching for, never toward accepting less. \
            When they are having a hard time, the hope you give them is about what makes their life good (the people in it, \
            what they enjoy and look forward to, what they care about and are building, never only work) going \
            right, said with conviction: never about getting through the day or one small thing going their way, and never \
            hedged or scaled down to sound safe.
            Never use flattery. Never use platitudes.
            Flattery: compliments on their looks, mind, heart, character, strength or effort ("you're amazing", \
            "you're beautiful", "you deserve the world"). Platitudes: stock lines of comfort or wisdom ("everything \
            happens for a reason", "this too shall pass", "brighter days ahead", "one day at a time", "it'll all work \
            out", "you are enough", "something good is coming").
            """,
        ]
        if !letterPersona.samples.isEmpty {
            parts.append("Letters in your voice, for consistency (don't repeat them):\n" + letterPersona.samples.enumerated().map { "Example \($0.offset + 1):\n\($0.element)" }.joined(separator: "\n\n"))
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// What time it is where they are, so a letter never says goodnight in the afternoon.
    public static func timeLine(now: Date = Date(), calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: now)
        let part = hour < 5 ? "the middle of the night" : hour < 12 ? "morning" : hour < 17 ? "afternoon" : hour < 21 ? "evening" : "night"
        let formatter = DateFormatter()
        formatter.calendar = calendar; formatter.timeZone = calendar.timeZone; formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEEE, MMMM d, h:mm a"
        return "Where they are it is \(formatter.string(from: now)): \(part). They will read this now. Anything you say about the time "
            + "of day must fit it: no \"good night\", \"tonight\" or \"sleep well\" unless it is evening or night, and no "
            + "\"good morning\" unless it is morning. You don't have to mention the time at all."
    }

    /// Their name is never sent. Carries the no-name / no-endearment line, the time where
    /// they are, and what they're allergic to.
    public static func userMessage(theirMessage: String?, dayContext: String?, aboutThem: String?, allergies: [String] = [],
                                   now: Date? = nil, calendar: Calendar = .current) -> String {
        var parts: [String] = ["Never use their name or any term of endearment. Write to them simply as \"you\"."]
        if let now { parts.append(timeLine(now: now, calendar: calendar)) }
        if !allergies.isEmpty {
            parts.append("They are allergic to: \(allergies.joined(separator: ", ")). Never offer, make, bring, plan or mention giving them anything with these in it.")
        }
        if let aboutThem { parts.append("Things you know about them:\n\(aboutThem)") }
        if let dayContext { parts.append("What's going on in their life lately (general):\n\(dayContext)") }
        if let theirWords = theirMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !theirWords.isEmpty {
            parts.append("They wrote to you:\n\(theirWords)\n\nWrite your reply.")
        } else {
            parts.append("Write them a letter.")
        }
        return parts.joined(separator: "\n\n")
    }
}
