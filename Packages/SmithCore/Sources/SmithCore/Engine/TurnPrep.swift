import Foundation

/// The pre-turn assessment: before the reply, the main AI reads the recent conversation and what is
/// known about the person, and notes what a good friend would naturally pick up on. Follow-ups,
/// questions about their life, and their interests and events that bear on this moment. It goes to
/// the reply as guidance to draw on, never as a menu: success is an engaging conversation.
public struct TurnPrep: Codable, Sendable, Equatable {
    /// Most items kept in each list, and the longest an item may be.
    public static let maxItems = 3
    /// The most recalled candidates passed on to the reply.
    public static let maxRecalled = 8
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
    /// The recalled candidates (by tag, "R3") that bear on what they're talking about now: these go to the reply.
    public var recalled: [String]
    /// What this person wants and hopes for in their own life, specific to them (from what is known
    /// and what they've said): what a reply, above all a pep talk, speaks to.
    public var theyWant: [String]

    public init(followUps: [String] = [], questions: [String] = [], relevantInterests: [String] = [], couldSave: [String] = [],
                recalled: [String] = [], theyWant: [String] = []) {
        self.theyWant = theyWant
        self.followUps = followUps
        self.questions = questions
        self.relevantInterests = relevantInterests
        self.couldSave = couldSave
        self.recalled = recalled
    }

    public var isEmpty: Bool { followUps.isEmpty && questions.isEmpty && relevantInterests.isEmpty && couldSave.isEmpty }

    enum CodingKeys: String, CodingKey {
        case followUps = "follow_ups"
        case questions
        case relevantInterests = "relevant_interests"
        case couldSave = "could_save"
        case recalled
        case theyWant = "they_want"
    }

    /// The three lists are required; what could be saved may be left out.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        followUps = try container.decode([String].self, forKey: .followUps)
        questions = try container.decode([String].self, forKey: .questions)
        relevantInterests = try container.decode([String].self, forKey: .relevantInterests)
        couldSave = try container.decodeIfPresent([String].self, forKey: .couldSave) ?? []
        recalled = try container.decodeIfPresent([String].self, forKey: .recalled) ?? []
        theyWant = try container.decodeIfPresent([String].self, forKey: .theyWant) ?? []
    }

    // MARK: The request

    public static let schema: JSONValue = ["type": "object", "properties": [
        "follow_ups": ["type": "array", "items": ["type": "string"]],
        "questions": ["type": "array", "items": ["type": "string"]],
        "relevant_interests": ["type": "array", "items": ["type": "string"]],
        "could_save": ["type": "array", "items": ["type": "string"]],
        "recalled": ["type": "array", "items": ["type": "string"]],
        "they_want": ["type": "array", "items": ["type": "string"]],
    ], "required": ["follow_ups", "questions", "relevant_interests", "could_save", "recalled", "they_want"], "additionalProperties": false]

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
                               avoidedSubjects: [String], recentlyRaised: [String] = [], memoryCandidates: [String] = [],
                               companionName: String, personName: String?) -> ClaudeRequest {
        let person = EngineTexts.personName(personName)
        var sections = ["<conversation>\n\(transcript)\n</conversation>"]
        if !memoryCandidates.isEmpty {
            sections.append("<memory_candidates>\n" + memoryCandidates.enumerated().map { index, candidate in "[\(candidateTag(index))] \(candidate)" }
                .joined(separator: "\n") + "\n</memory_candidates>")
        }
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
        var request = ClaudeRequest(model: model, maxTokens: 600, effort: "low",
                                    system: [SystemBlock(instructions(companionName: companionName, personName: personName))],
                                    messages: [["role": "user", "content": .string(sections.joined(separator: "\n\n"))]],
                                    jsonSchema: schema)
        // Declining to prepare is never counted as a refusal against them
        request.countsRefusals = false
        // A small job: each provider's least expensive model (the caller retries on the chosen one,
        // except on OpenAI, whose guidance is Luna only)
        request.light = true
        return request
    }

    /// The assessor's instructions with the names filled in (also shown in "See the full prompt").
    public static func instructions(companionName: String, personName: String?) -> String {
        EngineTexts.filled(EngineTexts.turnPrepInstructions, companion: companionName, person: EngineTexts.personName(personName))
    }

    /// The tag of the candidate at this position: R1, R2…
    public static func candidateTag(_ index: Int) -> String { "R\(index + 1)" }

    /// The positions of the candidates chosen, from their tags (unknown or repeated tags left out).
    public func recalledPositions(of candidateCount: Int) -> [Int] {
        var seen: Set<Int> = []
        return recalled.compactMap { tag in
            let digits = tag.trimmingCharacters(in: CharacterSet(charactersIn: "[] Rr"))
            guard let number = Int(digits), (1...candidateCount).contains(number), seen.insert(number - 1).inserted else { return nil }
            return number - 1
        }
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
        if !theyWant.isEmpty { lines.append("What they want: " + theyWant.joined(separator: "; ")) }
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
                        relevantInterests: tidied(decoded.relevantInterests, avoided), couldSave: tidied(decoded.couldSave, AvoidedSubjects([])),
                        recalled: Array(decoded.recalled.prefix(maxRecalled)), theyWant: tidied(decoded.theyWant, AvoidedSubjects([])))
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

    /// The potential topics and questions for the reply, best first: two follow-ups, a question and
    /// an interest at most.
    public var topics: [String] {
        var seen: Set<String> = []
        return (Array(followUps.prefix(2)) + Array(questions.prefix(1)) + Array(relevantInterests.prefix(1)))
            .filter { item in seen.insert(item.lowercased()).inserted }
    }
}

/// Everything the reply is given about them, in one block straight after Sam's reaction: Sam's role,
/// how they seem, the key things happening right now, the last conversation, how they like Sam to
/// be, what was recalled as relevant, the potential topics or questions, and what could be saved.
public struct ReplyGuidance: Sendable {
    /// Today's day key: the frame of reference for every date in it. nil leaves the line out.
    public var today: String?
    public var personMood: PersonMood?
    /// `DayOverview.keyThingsText()`.
    public var keyThings: String?
    /// `Aspirations.text`: their vision and the goals they're going after.
    public var reachingFor: String?
    /// Their health right now: today and the last days from Apple Health and their check-ins.
    public var health: String?
    public var lastConversation: (when: String, about: String)?
    public var likes: [String]
    /// What was recalled for this message, a line each (`RecallIndex.briefLine`).
    public var recalled: [String]
    public var prep: TurnPrep?
    /// They spoke earlier today (known even when that conversation has no summary yet).
    public var spokeToday: Bool
    /// Their message gives little to go on, so the companion leads: with this one thing, or (nil
    /// inside) something of its own. nil outside: no lead is asked for.
    public var lead: Lead?
    /// `LinguisticPrompt.reminder`: the selected voice, last of all.
    public var voiceReminder: String?

    public struct Lead: Sendable, Equatable {
        public var thing: String?
        public init(thing: String?) { self.thing = thing }
    }

    public init(today: String? = nil, personMood: PersonMood? = nil, keyThings: String? = nil, lastConversation: (when: String, about: String)? = nil,
                likes: [String] = [], recalled: [String] = [], prep: TurnPrep? = nil, spokeToday: Bool = false, lead: Lead? = nil,
                reachingFor: String? = nil, health: String? = nil, voiceReminder: String? = nil) {
        self.health = health
        self.voiceReminder = voiceReminder
        self.today = today; self.personMood = personMood; self.keyThings = keyThings; self.lastConversation = lastConversation
        self.reachingFor = reachingFor
        self.likes = likes; self.recalled = recalled; self.prep = prep; self.spokeToday = spokeToday; self.lead = lead
    }

    /// Whether a message gives little to go on: a few words, and not a question.
    public static func givesLittle(_ message: String) -> Bool {
        let words = message.split(whereSeparator: \.isWhitespace).count
        return words > 0 && words < littleWords && !message.contains("?")
    }
    static let littleWords = 10

    /// What the companion could open, best first, from today and their life: what the two of them
    /// talked about earlier today, then the assessment's topics, then today's wins and what they have
    /// on. Never an older conversation (it isn't where things stand), and never their priorities or
    /// tasks (leading with those is sending them back to work).
    public static func leadCandidates(prep: TurnPrep?, lastConversation: (when: String, about: String)?, overview: DayOverview?) -> [String] {
        var candidates: [String] = []
        if let lastConversation, lastConversation.when == MemoryDigest.earlierToday {
            candidates.append("where the two of you left off earlier today: " + MemoryDigest.endedAtSentence(lastConversation.about, within: 240))
        }
        candidates += prep?.topics ?? []
        if let overview {
            candidates += overview.wins.reversed().map { win in "their win today, \"\(win.text)\"" }
            candidates += overview.events.map { event in "what they have on today: \(event.title)" }
        }
        return candidates
    }

    public func text(companionName: String, personName: String?) -> String {
        let person = EngineTexts.personName(personName)
        var sections = [EngineTexts.turnPrepHeading + "\n" + EngineTexts.replyGuidanceRole]
        if let today { sections.append(EngineTexts.todayLine.replacingOccurrences(of: "{today}", with: Day.long(today))) }
        if let personMood {
            sections.append(personMood.guidanceLine(companionName: companionName, personName: personName) + "\n" + EngineTexts.personMoodDirective)
        }
        if let keyThings { sections.append(EngineTexts.keyThingsHeading + "\n" + keyThings) }
        if let reachingFor { sections.append(EngineTexts.reachingForHeading + "\n" + reachingFor) }
        if let health { sections.append(EngineTexts.healthHeading + "\n" + health) }
        if let lastConversation {
            // An earlier conversation today is carried into this one (not greeted over)
            let talkedToday = lastConversation.when == MemoryDigest.earlierToday
            sections.append(EngineTexts.lastConversationLine.replacingOccurrences(of: "{when}", with: lastConversation.when)
                .replacingOccurrences(of: "{about}", with: lastConversation.about) + (talkedToday ? "\n" + EngineTexts.talkedTodayLine : ""))
        }
        // They spoke earlier today in a conversation not summed up yet: still not a first hello
        if spokeToday, lastConversation?.when != MemoryDigest.earlierToday { sections.append(EngineTexts.spokeTodayLine) }
        if !likes.isEmpty { sections.append(EngineTexts.likesHeading + "\n" + likes.map { like in "- " + like }.joined(separator: "\n")) }
        if !recalled.isEmpty { sections.append(EngineTexts.recalledHeading + "\n" + recalled.map { line in "- " + line }.joined(separator: "\n")) }
        let topics = prep?.topics ?? []
        if !topics.isEmpty {
            sections.append(EngineTexts.topicsHeading + "\n" + topics.map { topic in "- " + topic }.joined(separator: "\n")
                            + "\n" + EngineTexts.turnPrepDirective)
        }
        if let theyWant = prep?.theyWant, !theyWant.isEmpty {
            sections.append(EngineTexts.theyWantHeading + "\n" + theyWant.map { item in "- " + item }.joined(separator: "\n"))
        }
        if let couldSave = prep?.couldSave, !couldSave.isEmpty {
            sections.append(EngineTexts.turnPrepCouldSave.replacingOccurrences(of: "{items}", with: couldSave.joined(separator: "; "))
                            + "\n" + EngineTexts.turnPrepSaveDirective)
        }
        // When they're down: lift them (near the end, where it weighs most)
        if let personMood, personMood.isDown { sections.append(EngineTexts.liftLine) }
        // Last, so it is the nearest thing to the reply: who leads, and with what
        if let lead {
            sections.append(lead.thing.map { thing in EngineTexts.leadLine.replacingOccurrences(of: "{thing}", with: thing) } ?? EngineTexts.leadOwnLine)
        } else {
            // Every reply takes the initiative, not only when their message says little
            sections.append(EngineTexts.keepGoingLine)
        }
        // The voice, very last: the nearest reminder of how to say it
        if let voiceReminder { sections.append(voiceReminder) }
        return EngineTexts.filled(sections.joined(separator: "\n\n"), companion: companionName, person: person)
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
        if !interestIDs.isDisjoint(with: InterestMatcher.detect(in: text)) { return true }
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
