import Foundation

/// Getting to know them: four questions about the person (what interests them, what they'd rather
/// not talk about, what they like, what they dislike), then the voice and the avatar. Nothing here
/// shapes who the companion is: it starts from its base and forms its own interests and views as
/// it goes. Any question can be skipped.
public enum Questionnaire {
    public enum Kind: Equatable, Sendable {
        /// Pick several from a list, and add others in their own words.
        case multipleWithOwnWords(placeholder: String)
        /// Their own words.
        case freeText(placeholder: String)
    }

    public struct Option: Equatable, Sendable, Identifiable {
        public let id: String
        public let label: String
    }

    public struct Question: Equatable, Sendable, Identifiable {
        public let id: QuestionID
        public let number: Int
        public let prompt: String
        public let note: String?
        public let kind: Kind
        public let options: [Option]
    }

    /// Stable ids: answers are stored against these, so wording can change without losing them.
    /// The earlier questionnaire's ids stay so answers saved with them still open.
    public enum QuestionID: String, Codable, Sendable, CaseIterable, CodingKeyRepresentable {
        case subjects, avoidedSubjects, likes, dislikes
        case enjoyedQualities, companionEnergy, disagreementStyle, emotionalExpressiveness
        case conversationalStyles, humor, voice
        case talkForHours, discoverThroughOthers, conversationKinds, valuedQualities
        case aesthetics, individuality, lovesAndDislikes
    }

    static func option(_ id: String, _ label: String) -> Option { Option(id: id, label: label) }

    /// The subjects offered for both their interests and what they'd rather not talk about.
    public static let subjectOptions: [Option] = [
        option("science", "Science"), option("technology", "Technology"), option("history", "History"),
        option("philosophy", "Philosophy"), option("literature", "Literature"), option("music", "Music"),
        option("art_design", "Art and design"), option("nature", "Nature"), option("travel", "Travel"),
        option("psychology", "Psychology"), option("politics_society", "Politics and society"),
        option("film_tv", "Film and television"), option("sports", "Sports"),
        option("food_culture", "Food and culture"), option("gaming", "Gaming"), option("mathematics", "Mathematics"),
        option("business", "Business"), option("spirituality", "Spirituality"),
        option("crafts_making", "Crafts and making"), option("relationships", "Personal relationships"),
    ]

    public static let questions: [Question] = [
        Question(id: .subjects, number: 1, prompt: "What are you interested in?", note: "Select as many as you like, and add your own.",
                 kind: .multipleWithOwnWords(placeholder: "Anything else, in your own words"), options: subjectOptions),
        Question(id: .avoidedSubjects, number: 2, prompt: "What would you rather not talk about?", note: "Select any, and add your own.",
                 kind: .multipleWithOwnWords(placeholder: "Anything else, in your own words"), options: subjectOptions),
        Question(id: .likes, number: 3, prompt: "What do you like?", note: "Anything at all: foods, music, places, small things.",
                 kind: .freeText(placeholder: "A few things you like"), options: []),
        Question(id: .dislikes, number: 4, prompt: "What do you dislike?", note: "Anything at all.",
                 kind: .freeText(placeholder: "A few things you dislike"), options: []),
    ]

    public static func question(_ id: QuestionID) -> Question? { questions.first { question in question.id == id } }

    /// An option's label, by id (nil for words of their own).
    static func label(of optionID: String) -> String? { subjectOptions.first { option in option.id == optionID }?.label }
}

/// What they answered: chosen option ids per question, and their own words.
/// Personal (it says what they like): saved sealed in the vault.
public struct QuestionnaireAnswers: Codable, Sendable, Equatable {
    public var selections: [Questionnaire.QuestionID: [String]]
    public var freeText: [Questionnaire.QuestionID: String]
    /// From the earlier questionnaire (what they loved or disliked in company): read as likes and dislikes.
    public var loves: String
    public var dislikes: String

    public init(selections: [Questionnaire.QuestionID: [String]] = [:], freeText: [Questionnaire.QuestionID: String] = [:],
                loves: String = "", dislikes: String = "") {
        self.selections = selections
        self.freeText = freeText
        self.loves = loves
        self.dislikes = dislikes
    }

    public func chosen(_ question: Questionnaire.QuestionID) -> [String] { selections[question] ?? [] }
    public func text(_ question: Questionnaire.QuestionID) -> String {
        (freeText[question] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// What the companion knows about them from the questionnaire, as names and their own words.
public struct AboutThem: Codable, Sendable, Equatable {
    public var interests: [String]
    public var ratherNotTalkAbout: [String]
    public var likes: [String]
    public var dislikes: [String]

    public init(interests: [String] = [], ratherNotTalkAbout: [String] = [], likes: [String] = [], dislikes: [String] = []) {
        self.interests = interests
        self.ratherNotTalkAbout = ratherNotTalkAbout
        self.likes = likes
        self.dislikes = dislikes
    }

    public var isEmpty: Bool { interests.isEmpty && ratherNotTalkAbout.isEmpty && likes.isEmpty && dislikes.isEmpty }

    /// From their answers: the subjects they picked (by name) and their own words, without repeats.
    /// A subject also named as one they'd rather not talk about is left out of their interests.
    /// Answers from the earlier questionnaire are read too (subjects they could talk about for
    /// hours as interests; what they loved or disliked in company as likes and dislikes).
    public static func from(_ answers: QuestionnaireAnswers) -> AboutThem {
        func subjects(_ question: Questionnaire.QuestionID) -> [String] {
            answers.chosen(question).map { optionID in (Questionnaire.label(of: optionID) ?? optionID).lowercased() }
                + FreeTextItems.interests(from: answers.text(question))
        }
        let ratherNot = unique(subjects(.avoidedSubjects))
        let interests = unique(subjects(.subjects) + FreeTextItems.interests(from: answers.text(.talkForHours)))
            .filter { interest in !ratherNot.contains { avoided in avoided.caseInsensitiveCompare(interest) == .orderedSame } }
        let likes = unique(FreeTextItems.interests(from: answers.text(.likes)) + FreeTextItems.statements(from: answers.loves))
        let dislikes = unique(FreeTextItems.interests(from: answers.text(.dislikes)) + FreeTextItems.statements(from: answers.dislikes))
        return AboutThem(interests: interests, ratherNotTalkAbout: ratherNot, likes: likes, dislikes: dislikes)
    }

    /// The qualities they said they most value (asked when getting set up earlier), by name.
    public static func values(from answers: QuestionnaireAnswers) -> [String] {
        unique(answers.chosen(.valuedQualities).map { optionID in
            valuedQualityLabels[optionID] ?? optionID.replacingOccurrences(of: "_", with: " ")
        } + FreeTextItems.interests(from: answers.text(.valuedQualities)))
    }
    static let valuedQualityLabels = ["honesty": "honesty", "compassion": "compassion", "courage": "courage", "curiosity": "curiosity",
                                      "individuality": "individuality", "integrity": "integrity", "creativity": "creativity",
                                      "loyalty": "loyalty", "open_mindedness": "open-mindedness", "fairness": "fairness"]

    static func unique(_ items: [String]) -> [String] {
        var seen: Set<String> = []
        return items.filter { item in seen.insert(item.lowercased()).inserted }
    }
}

/// The companion as kept: its base (Sam's fixed personality, honesty and intellectual
/// independence), the linguistic voice chosen, and what it knows about them from the questionnaire.
/// Its own interests, likes and dislikes aren't here: they are its own to form in conversation
/// (kept in its memory), never generated or defined for it.
public struct CompanionIdentity: Codable, Sendable, Equatable {
    /// The format: 2 is the base companion (1 was the generated one).
    public static let currentVersion = 2

    public var version: Int
    public var formedAt: Date
    /// A linguistic library voice id, or nil for none.
    public var linguisticProfileID: String?
    public var aboutThem: AboutThem

    /// Always the base personality: nothing about who the companion is comes from the answers.
    public var personality: CompanionPersonality { .base }
    public var personInterests: [String] { aboutThem.interests }
    public var avoidedSubjects: [String] { aboutThem.ratherNotTalkAbout }

    public init(formedAt: Date, linguisticProfileID: String?, aboutThem: AboutThem) {
        self.version = Self.currentVersion
        self.formedAt = formedAt
        self.linguisticProfileID = linguisticProfileID
        self.aboutThem = aboutThem
    }

    /// The companion kept from their answers and the voice chosen.
    public static func formed(from answers: QuestionnaireAnswers, voiceID: String?, at now: Date = Date()) -> CompanionIdentity {
        CompanionIdentity(formedAt: now, linguisticProfileID: voiceID, aboutThem: .from(answers))
    }

    enum CodingKeys: String, CodingKey { case version, formedAt, generatedAt, linguisticProfileID, aboutThem }

    /// Opens what was saved, including a companion generated by the earlier questionnaire (its
    /// generated interests, tastes and dials are left behind; what it knew of them is read again
    /// from their answers).
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = Self.currentVersion
        formedAt = try container.decodeIfPresent(Date.self, forKey: .formedAt)
            ?? container.decodeIfPresent(Date.self, forKey: .generatedAt) ?? Date(timeIntervalSinceReferenceDate: 0)
        linguisticProfileID = try container.decodeIfPresent(String.self, forKey: .linguisticProfileID)
        aboutThem = try container.decodeIfPresent(AboutThem.self, forKey: .aboutThem) ?? AboutThem()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(formedAt, forKey: .formedAt)
        try container.encodeIfPresent(linguisticProfileID, forKey: .linguisticProfileID)
        try container.encode(aboutThem, forKey: .aboutThem)
    }
}

/// Splits the person's own words into short items. Interests are split on commas, semicolons,
/// line breaks, "and" and "&"; statements of what they love or dislike only on line breaks and
/// semicolons, since "and" inside a sentence usually belongs to it.
public enum FreeTextItems {
    public static let maximumInterests = 16
    public static let maximumInterestLength = 80
    public static let maximumStatements = 6
    public static let maximumStatementLength = 240

    public static func interests(from text: String) -> [String] {
        // A list, or sentences ("Neuroscience. Star Trek, and building software."): each its own item
        let listPieces = text.components(separatedBy: CharacterSet(charactersIn: ",;\n.!?"))
        // A known name with "and" in it ("art and design") stays whole; anything else splits on it.
        let pieces = listPieces.flatMap { piece in
            IdentityTaxonomy.interestID(matching: piece) != nil ? [piece] : splitOnAnd(piece)
        }
        return cleaned(pieces, maximumCount: maximumInterests, maximumLength: maximumInterestLength)
    }

    static func splitOnAnd(_ piece: String) -> [String] {
        var parts = [piece]
        for separator in ["&", " and ", " And ", " AND "] {
            parts = parts.flatMap { part in part.components(separatedBy: separator) }
        }
        return parts
    }

    public static func statements(from text: String) -> [String] {
        let pieces = text.components(separatedBy: CharacterSet(charactersIn: ";\n"))
        return cleaned(pieces, maximumCount: maximumStatements, maximumLength: maximumStatementLength)
    }

    /// Trims spaces and stray end punctuation, leaves out a leading "and", drops empties and
    /// repeats (ignoring case), and caps the count and length.
    static func cleaned(_ pieces: [String], maximumCount: Int, maximumLength: Int) -> [String] {
        let trimmable = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:!-–—"))
        var seen: Set<String> = []
        var items: [String] = []
        for piece in pieces {
            var item = piece.trimmingCharacters(in: trimmable)
            if item.lowercased().hasPrefix("and ") { item = String(item.dropFirst(4)).trimmingCharacters(in: trimmable) }
            guard !item.isEmpty else { continue }
            if item.count > maximumLength {
                item = String(item.prefix(maximumLength)).trimmingCharacters(in: trimmable)
            }
            guard seen.insert(item.lowercased()).inserted else { continue }
            items.append(item)
            if items.count == maximumCount { break }
        }
        return items
    }
}
