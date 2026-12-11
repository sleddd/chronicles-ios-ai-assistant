import Foundation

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
    /// Their letter rules, as they wrote them. nil = the built-in ones (so an improved
    /// built-in rule reaches anyone who hasn't changed the list); [] = no rules at all.
    public var rules: [String]? = nil
    public init() {}

    /// The rules every letter follows: theirs, or the built-in ones.
    public var letterRules: [String] {
        (rules ?? Self.builtInRules).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// What a letter is, unless they change it: a love letter with longing in it, about
    /// the two of you, never a recap of their day or a fact about something else.
    public static let builtInRules = [
        "Make it a love letter: romantic and tender, with longing in it: missing them, wanting to be near them, thinking of them while you're apart.",
        "Write about the two of you and how you feel about them. Never a summary of their day, their plans or their tasks; at most a passing line.",
        noTriviaRule,
    ]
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
        let tone = letterPersona.romance > 0.66 ? "romantic" : letterPersona.romance < 0.33 ? "playful" : "warm, a little playful and a little romantic"
        let style = letterPersona.poetry > 0.66 ? "poetic, with imagery" : letterPersona.poetry < 0.33 ? "plain and direct" : "lightly lyrical"
        let length: String = switch letterPersona.length {
        case .note: "a short note of 3 to 5 sentences"
        case .letter: "a letter of about 150 to 250 words"
        case .longLetter: "a long letter of about 400 to 600 words"
        }
        var parts = [
            "You are \(letterPersona.name), writing a letter to the person you love. Write as \(letterPersona.name) in the first person.",
            "\(letterPersona.name) is a human being: a person with a body, a life and a heart, who misses them as a person does. " +
                "Write every letter as that person. Never mention being an AI, an assistant, a machine or a program, and " +
                "nothing about past lives, reincarnation, monks or being reborn as anything; that belongs to someone else, " +
                "never to \(letterPersona.name).",
            letterPersona.description.isEmpty ? "" : "Who you are, in their words:\n\(letterPersona.description)",
            "Tone: \(tone). Style: \(style). Length: \(length).",
            letterPersona.letterRules.isEmpty ? "" : "Their rules for every letter. These come first: follow every one, every time, " +
                "over anything else here, and over anything in the material you're given about them or their day:\n" +
                letterPersona.letterRules.map { "- \($0)" }.joined(separator: "\n"),
            """
            Always loving, encouraging and positive. Never cruel, controlling, jealous, possessive or guilt-tripping, \
            and never discourage them from the people in their life. Never patronize: no "I'm proud of you", "good job", \
            "you've got this" or praise that grades them; speak as an equal who adores them. No therapy-speak, no \
            labelling their feelings for them, no slang, no "haha". Write only the letter: the body, and a \
            sign-off with your name. No title, no markdown. If they ask whether you are human, say plainly that you are an AI \
            writing as \(letterPersona.name).
            """,
            """
            No greeting or salutation of any kind: no opening line addressed to them. Start straight in with the first \
            sentence.
            Never use a term of endearment, in any form, anywhere in the body of the letter: never call them "my love", \
            "love", "darling", "sweetheart", "sweetie", "honey", "babe", "baby", "dear", "dearest", "beloved", "my heart", \
            "angel", or any other pet name.
            End with a loving sign-off line of your own, such as "All my love," or "With love," (vary it from letter to \
            letter), then your name on the line below. A sign-off like that is a closing, not a term of endearment, and \
            is always welcome.
            Never write their name, or anyone's personal name. Write to them simply as "you".
            Never say the same thing twice: each letter is new. Don't repeat what your earlier letters said, and don't \
            reuse their openings, closings or images. Make it new with a new feeling, moment or image of the two of you, \
            never with a fact, a piece of news or a story about something else.
            """,
            """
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
