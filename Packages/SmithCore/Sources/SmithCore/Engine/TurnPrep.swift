import Foundation

/// The pre-turn assessment: before the reply, the main AI reads the recent conversation and what is
/// known about the person, and notes what a good friend would naturally pick up on. Follow-ups,
/// questions about their life, and their interests and events that bear on this moment. It goes to
/// the reply as guidance to draw on, never as a menu: success is an engaging conversation.
public struct TurnPrep: Codable, Sendable, Equatable {
    /// Most items kept in each list, and the longest an item may be.
    public static let maxItems = 3
    public static let maxItemLength = 140
    /// Recent turns the assessor reads.
    public static let turnsRead = 8
    /// How long a single turn may be in what it reads.
    static let turnLength = 600

    public var followUps: [String]
    public var questions: [String]
    public var relevantInterests: [String]
    /// What they said that belongs in one of their Chronicles topics ("soup for lunch → Meals"),
    /// for the companion to offer to save.
    public var couldSave: [String]

    public init(followUps: [String] = [], questions: [String] = [], relevantInterests: [String] = [], couldSave: [String] = []) {
        self.followUps = followUps
        self.questions = questions
        self.relevantInterests = relevantInterests
        self.couldSave = couldSave
    }

    public var isEmpty: Bool { followUps.isEmpty && questions.isEmpty && relevantInterests.isEmpty && couldSave.isEmpty }

    enum CodingKeys: String, CodingKey {
        case followUps = "follow_ups"
        case questions
        case relevantInterests = "relevant_interests"
        case couldSave = "could_save"
    }

    /// The three lists are required; what could be saved may be left out.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        followUps = try container.decode([String].self, forKey: .followUps)
        questions = try container.decode([String].self, forKey: .questions)
        relevantInterests = try container.decode([String].self, forKey: .relevantInterests)
        couldSave = try container.decodeIfPresent([String].self, forKey: .couldSave) ?? []
    }

    // MARK: The request

    public static let schema: JSONValue = ["type": "object", "properties": [
        "follow_ups": ["type": "array", "items": ["type": "string"]],
        "questions": ["type": "array", "items": ["type": "string"]],
        "relevant_interests": ["type": "array", "items": ["type": "string"]],
        "could_save": ["type": "array", "items": ["type": "string"]],
    ], "required": ["follow_ups", "questions", "relevant_interests", "could_save"], "additionalProperties": false]

    /// The recent conversation as the assessor reads it: what they said and what the companion
    /// said, text only (tool results never reach it, so outside text can't steer it).
    public static func transcript(_ turns: [(fromPerson: Bool, text: String)], companionName: String, personName: String?) -> String {
        let person = EngineTexts.personName(personName)
        return turns.suffix(turnsRead).map { turn in
            let speaker = turn.fromPerson ? person : companionName
            let text = turn.text.count > turnLength ? String(turn.text.prefix(turnLength)) + "…" : turn.text
            return "\(speaker): \(text)"
        }.joined(separator: "\n\n")
    }

    public static func request(model: ClaudeModel, transcript: String, personContext: String?, carried: TurnPrep?,
                               avoidedSubjects: [String], recentlyRaised: [String] = [],
                               companionName: String, personName: String?) -> ClaudeRequest {
        let person = EngineTexts.personName(personName)
        var sections = ["<conversation>\n\(transcript)\n</conversation>"]
        if let personContext, !personContext.isEmpty {
            sections.append("<known_about_\(Self.tagSafe(person))>\n\(personContext)\n</known_about_\(Self.tagSafe(person))>")
        }
        if let carried, !carried.isEmpty {
            sections.append("<last_turn_notes>\n" + carried.listing() + "\n</last_turn_notes>\nKeep what still applies, drop what has been taken up or has passed.")
        }
        if !recentlyRaised.isEmpty {
            sections.append("<raised_in_earlier_conversations>\n" + recentlyRaised.map { item in "- " + item }.joined(separator: "\n")
                + "\n</raised_in_earlier_conversations>\nThese were already brought up in earlier conversations. Don't suggest them, "
                + "or anything the recent conversations in memory already covered, unless something new has happened since.")
        }
        if !avoidedSubjects.isEmpty {
            sections.append("Subjects \(person) would rather not talk about (never include): " + avoidedSubjects.joined(separator: ", ") + ".")
        }
        var request = ClaudeRequest(model: model, maxTokens: 400, effort: "low",
                                    system: [SystemBlock(instructions(companionName: companionName, personName: personName))],
                                    messages: [["role": "user", "content": .string(sections.joined(separator: "\n\n"))]],
                                    jsonSchema: schema)
        // Declining to prepare is never counted as a refusal against them
        request.countsRefusals = false
        return request
    }

    /// The assessor's instructions with the names filled in (also shown in "See the full prompt").
    public static func instructions(companionName: String, personName: String?) -> String {
        EngineTexts.filled(EngineTexts.turnPrepInstructions, companion: companionName, person: EngineTexts.personName(personName))
    }

    static func tagSafe(_ name: String) -> String {
        let letters = name.lowercased().filter { character in character.isLetter }
        return letters.isEmpty ? "person" : letters
    }

    func listing() -> String {
        var lines: [String] = []
        if !followUps.isEmpty { lines.append("Follow-ups: " + followUps.joined(separator: "; ")) }
        if !questions.isEmpty { lines.append("Questions: " + questions.joined(separator: "; ")) }
        if !relevantInterests.isEmpty { lines.append("Interests and events: " + relevantInterests.joined(separator: "; ")) }
        if !couldSave.isEmpty { lines.append("Could be saved: " + couldSave.joined(separator: "; ")) }
        return lines.joined(separator: "\n")
    }

    // MARK: Reading the answer

    /// The assessor's answer, tidied: trimmed, short, no repeats, capped, and nothing that touches
    /// a subject they'd rather not talk about. Nil when it isn't the expected shape.
    public static func parse(_ text: String, avoidedSubjects: [String] = []) -> TurnPrep? {
        let jsonText: Substring
        if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end {
            jsonText = text[start...end]
        } else {
            return nil
        }
        guard let decoded = try? JSONDecoder().decode(TurnPrep.self, from: Data(jsonText.utf8)) else { return nil }
        let avoided = AvoidedSubjects(avoidedSubjects)
        return TurnPrep(followUps: tidied(decoded.followUps, avoided), questions: tidied(decoded.questions, avoided),
                        relevantInterests: tidied(decoded.relevantInterests, avoided), couldSave: tidied(decoded.couldSave, AvoidedSubjects([])))
    }

    static func tidied(_ items: [String], _ avoided: AvoidedSubjects) -> [String] {
        var seen: Set<String> = []
        var kept: [String] = []
        for item in items {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= maxItemLength, !avoided.touches(trimmed),
                  seen.insert(trimmed.lowercased()).inserted else { continue }
            kept.append(trimmed)
            if kept.count == maxItems { break }
        }
        return kept
    }

    // MARK: The guidance for the reply

    /// The guidance as it goes into the reply's prompt; nil when there is nothing to offer.
    public func guidanceText(companionName: String, personName: String?) -> String? {
        Self.guidanceText(prep: self, personMood: nil, companionName: companionName, personName: personName)
    }

    /// The guidance for the reply: how they seem, then what to take up, each with what to do with
    /// it. Either may be missing (no reading yet; no notes this turn); nil when both are.
    public static func guidanceText(prep: TurnPrep?, personMood: PersonMood?, companionName: String, personName: String?) -> String? {
        let notes = prep.flatMap { prep in prep.isEmpty ? nil : prep }
        guard notes != nil || personMood != nil else { return nil }
        let person = EngineTexts.personName(personName)
        var lines = [EngineTexts.turnPrepHeading]
        if let personMood { lines.append(personMood.guidanceLine(companionName: companionName, personName: personName)) }
        if let notes {
            let lists: [(template: String, items: [String])] = [
                (EngineTexts.turnPrepFollowUps, notes.followUps),
                (EngineTexts.turnPrepQuestions, notes.questions),
                (EngineTexts.turnPrepInterests, notes.relevantInterests),
                (EngineTexts.turnPrepCouldSave, notes.couldSave),
            ]
            for list in lists where !list.items.isEmpty {
                lines.append(list.template.replacingOccurrences(of: "{items}", with: list.items.joined(separator: "; ")))
            }
        }
        if personMood != nil { lines.append(EngineTexts.personMoodDirective) }
        if let notes, !(notes.followUps.isEmpty && notes.questions.isEmpty && notes.relevantInterests.isEmpty) {
            lines.append(EngineTexts.turnPrepDirective)
        }
        if let notes, !notes.couldSave.isEmpty { lines.append(EngineTexts.turnPrepSaveDirective) }
        return EngineTexts.filled(lines.joined(separator: "\n"), companion: companionName, person: person)
    }
}

/// The subjects they'd rather not talk about, matched against a line of text: by the identity
/// library's interests when the subject is one of them, and by its own words otherwise.
struct AvoidedSubjects {
    let interestIDs: Set<String>
    let words: [String]

    init(_ subjects: [String]) {
        interestIDs = Set(subjects.compactMap { subject in IdentityTaxonomy.interestID(matching: subject) })
        words = subjects.map { subject in subject.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { subject in !subject.isEmpty }
    }

    func touches(_ text: String) -> Bool {
        if !interestIDs.isDisjoint(with: IdentityEncounters.detect(in: text)) { return true }
        let lowered = text.lowercased()
        return words.contains { subject in
            lowered.range(of: "\\b" + NSRegularExpression.escapedPattern(for: subject) + "\\b", options: .regularExpression) != nil
        }
    }
}

/// Something in their message that belongs in one of their Chronicles topics, recognised on the
/// device by words: their topic names themselves, and the usual cues for common kinds of topic
/// (meals, wins, exercise, sleep, media, symptoms, medication). The backstop for the on-device
/// model, so an offer to save never depends on anything arriving in time.
public enum TopicMention {
    /// Cues by kind of topic: a topic whose name holds one of `nameWords` is spotted by `pattern`.
    static let cues: [(nameWords: [String], pattern: String)] = [
        (["meal", "food", "eat", "nutrition", "diet"], MealMention.mealWords),
        (["win", "accomplish", "achievement", "progress"],
         #"\b(finished|shipped|launched|got it working|figured (it )?out|proud|nailed|accomplished|completed|managed to|fixed|solved|a win)\b"#),
        (["exercise", "workout", "fitness", "training", "movement"],
         #"\b(workout|worked out|gym|went for a (run|jog|walk|swim|ride|hike)|ran \d|jogged|walked \d|walked (to|around)|hiked|yoga|swam|lifted|cycling|bike ride|stretched)\b"#),
        (["sleep"], #"\b(slept|sleeping|nap|napped|insomnia|woke up|couldn't sleep|couldnt sleep)\b"#),
        (["media", "book", "movie", "film", "tv", "show", "music", "reading", "watch"],
         #"\b(watched|watching|reading|finished the book|listening to|binged|episode|movie|film|album|podcast|season)\b"#),
        (["symptom", "health", "pain"], #"\b(headache|migraine|nausea|nauseous|pain|sore|fever|dizzy|cough|cramps|flare)\b"#),
        (["medication", "med", "dose", "supplement"], #"\b(took my|meds|medication|pill|pills|dose|supplement)\b"#),
    ]

    /// The topics (of those given, by name) their message has something for.
    public static func spot(_ message: String, topics: [String]) -> [String] {
        let lowered = message.lowercased()
        return topics.filter { topic in
            let name = topic.lowercased()
            // The topic named outright ("for my Garden topic", "garden"), singular or plural
            let nameWords = name.split { character in !character.isLetter }.map(String.init).filter { word in word.count >= 4 }
            let named = nameWords.contains { word in
                let stem = word.hasSuffix("s") ? String(word.dropLast()) : word
                return lowered.range(of: "\\b" + NSRegularExpression.escapedPattern(for: stem) + "s?\\b", options: .regularExpression) != nil
            }
            if named { return true }
            return cues.contains { cue in
                cue.nameWords.contains { word in name.contains(word) }
                    && lowered.range(of: cue.pattern, options: .regularExpression) != nil
                    && (!cue.nameWords.contains("meal") || MealMention.mentionsMeal(message))
            }
        }
    }

    /// The guidance line's item for a topic spotted by words.
    public static func couldSaveItem(topic: String) -> String { "what they just mentioned → \(topic)" }
}

/// A meal in their message ("dinner", "I ate", "ordered…for delivery"), less what only sounds like one.
public enum MealMention {
    static let mealWords = #"\b(breakfast|brunch|lunch|dinner|supper|snack|snacking|dessert|takeout|take-out|delivery|ate|eaten|eating|ordered|ordering)\b"#
    /// Not a meal they had: a meeting at lunch, a lunch break, food only talked about as not had.
    static let notAMeal = #"\b(lunch (meeting|break)|dinner (meeting|party plans)|haven't eaten|havent eaten|didn't eat|didnt eat|not eating|skipped (breakfast|lunch|dinner))\b"#

    public static func mentionsMeal(_ message: String) -> Bool {
        message.range(of: mealWords, options: [.regularExpression, .caseInsensitive]) != nil
            && message.range(of: notAMeal, options: [.regularExpression, .caseInsensitive]) == nil
    }
}
