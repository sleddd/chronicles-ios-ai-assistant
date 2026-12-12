import Foundation

/// Turns questionnaire answers into a compatibility profile: what kind of companion would
/// complement the person. It never describes the person, and the profile never becomes the
/// companion directly (the identity generator reads it). Pure: same answers, same profile.
public enum CompatibilityScoring {
    public static func profile(from answers: QuestionnaireAnswers) -> CompatibilityProfile {
        CompatibilityProfile(
            personalityPreferences: .init(traitWeights: traitWeights(from: answers)),
            expressionPreferences: .init(
                voiceScores: voiceScores(from: answers),
                humor: knownOptions(answers.chosen(.humor), in: .humor),
                spokenVoice: answers.single(.voice).flatMap { spoken in knownOptions([spoken], in: .voice).first }
            ),
            identityPreferences: .init(
                sharedInterests: sharedInterests(from: answers),
                discoveryInterests: FreeTextItems.interests(from: answers.text(.discoverThroughOthers)),
                conversationInterests: knownOptions(answers.chosen(.conversationKinds), in: .conversationKinds),
                values: knownOptions(answers.chosen(.valuedQualities), in: .valuedQualities),
                aestheticPreferences: knownOptions(answers.chosen(.aesthetics), in: .aesthetics),
                avoidedInterests: avoidedInterests(from: answers),
                passedOverSubjects: passedOverSubjects(from: answers)
            ),
            explicitPreferences: FreeTextItems.statements(from: answers.loves),
            explicitDislikes: FreeTextItems.statements(from: answers.dislikes)
        )
    }

    // MARK: Personality (questions 1–4)

    /// Sums every chosen option's weights over the starting point, then keeps each dial in its
    /// allowed range. Honesty-humility is never scored: it is fixed by the companion's standard.
    static func traitWeights(from answers: QuestionnaireAnswers) -> [PersonalityAxis: Double] {
        var weights = ScoringMatrix.traitStartingPoint
        for question in ScoringMatrix.personalityQuestions {
            let table = ScoringMatrix.traitWeights[question] ?? [:]
            for optionID in answers.chosen(question) {
                for (axis, weight) in table[optionID] ?? [:] where axis != .honestyHumility {
                    weights[axis, default: 0] += weight
                }
            }
        }
        var bounded: [PersonalityAxis: Double] = [:]
        for axis in PersonalityAxis.allCases where axis != .honestyHumility {
            let range = ScoringMatrix.traitRange[axis] ?? TraitDial.minimum...TraitDial.maximum
            bounded[axis] = TraitDial.roundedToTenth(clampedBetween(weights[axis] ?? 0, range.lowerBound, range.upperBound))
        }
        return bounded
    }

    // MARK: Expression (questions 5–7)

    static func voiceScores(from answers: QuestionnaireAnswers) -> [String: Double] {
        var scores: [String: Double] = [:]
        for question in ScoringMatrix.expressionQuestions {
            let table = ScoringMatrix.voiceWeights[question] ?? [:]
            for optionID in answers.chosen(question) {
                for (voiceID, weight) in table[optionID] ?? [:] {
                    scores[voiceID, default: 0] += weight
                }
            }
        }
        return scores
    }

    // MARK: Identity (questions 8–15)

    /// Subjects they picked (question 8 ids) first, then their own words from question 9, without
    /// repeating a subject they named both ways.
    static func sharedInterests(from answers: QuestionnaireAnswers) -> [String] {
        var interests = knownOptions(answers.chosen(.subjects), in: .subjects)
        for phrase in FreeTextItems.interests(from: answers.text(.talkForHours)) {
            let resolvedID = IdentityTaxonomy.interestID(matching: phrase)
            let alreadyThere = interests.contains { existing in
                existing.caseInsensitiveCompare(phrase) == .orderedSame || (resolvedID != nil && existing == resolvedID)
            }
            if !alreadyThere { interests.append(phrase) }
        }
        return interests
    }

    /// Subjects picked as "rather not" (ids), then their own words for others.
    static func avoidedInterests(from answers: QuestionnaireAnswers) -> [String] {
        knownOptions(answers.chosen(.avoidedSubjects), in: .avoidedSubjects)
            + FreeTextItems.interests(from: answers.text(.avoidedSubjects))
    }

    /// The subjects question 8 offered that they didn't pick, only when they picked something
    /// there (a skipped question says nothing).
    static func passedOverSubjects(from answers: QuestionnaireAnswers) -> [String] {
        let picked = Set(answers.chosen(.subjects))
        guard !picked.isEmpty else { return [] }
        return Questionnaire.subjectOptions.map(\.id).filter { subjectID in !picked.contains(subjectID) }
    }

    /// Only ids the question actually offers, in the order given, without repeats: stored answers
    /// from an older wording can't inject unknown values.
    static func knownOptions(_ chosen: [String], in question: Questionnaire.QuestionID) -> [String] {
        let offered = Set(Questionnaire.question(question)?.options.map(\.id) ?? [])
        var seen: Set<String> = []
        return chosen.filter { optionID in offered.contains(optionID) && seen.insert(optionID).inserted }
    }
}

/// The scoring matrix: every weight the questionnaire puts on the trait dials and the linguistic
/// voices, in one place so it can be tuned without touching the scoring code. The weights are a
/// first design, not a validated instrument.
public enum ScoringMatrix {
    static let personalityQuestions: [Questionnaire.QuestionID] =
        [.enjoyedQualities, .companionEnergy, .disagreementStyle, .emotionalExpressiveness]
    static let expressionQuestions: [Questionnaire.QuestionID] = [.conversationalStyles, .humor, .voice]

    /// Where every companion starts before the answers move it. Attachment anxiety starts fully
    /// secure: an anxious companion drifts toward sycophancy, so no answer should create one.
    public static let traitStartingPoint: [PersonalityAxis: Double] = [.attachmentAnxiety: -2]

    /// The range each scored dial may land in. Attachment anxiety stays secure whatever is chosen;
    /// avoidance never reaches either extreme, so warmth never turns into dependency and
    /// independence never turns into coldness.
    public static let traitRange: [PersonalityAxis: ClosedRange<Double>] = [
        .attachmentAnxiety: -2 ... -1,
        .attachmentAvoidance: -1.5 ... 1,
    ]

    public static let traitWeights: [Questionnaire.QuestionID: [String: [PersonalityAxis: Double]]] = [
        // Q1: qualities they enjoy in people. Several may be chosen, so each weight is modest.
        .enjoyedQualities: [
            // Warmth is closeness: communion, and a little less distance.
            "warmth": [.communion: 1, .attachmentAvoidance: -0.5],
            "curiosity": [.openness: 1],
            // Confidence is a mind of its own, with a little self-sufficiency.
            "confidence": [.agency: 1, .attachmentAvoidance: 0.25],
            // Spontaneity is part good humor, part appetite for the new.
            "playfulness": [.valence: 0.5, .openness: 0.5],
            "calm": [.reactivity: -1],
            "imagination": [.openness: 1],
            "reliability": [.conscientiousness: 1],
            "optimism": [.valence: 1],
        ],
        // Q2: the energy they enjoy is mostly how strongly feeling shows (reactivity).
        .companionEnergy: [
            "calm": [.reactivity: -1],
            "balanced": [.reactivity: -0.5],
            "animated": [.reactivity: 0.5, .valence: 0.5],
            "intense": [.reactivity: 1, .agency: 0.25],
        ],
        // Q3: how they like disagreement is how readily the companion holds its own view (agency).
        .disagreementStyle: [
            "direct": [.agency: 1],
            // Weighing both sides is openness and care more than force.
            "both_sides": [.openness: 0.5, .communion: 0.25],
            "gentle_candid": [.agency: 0.5, .communion: 0.5],
            "debate": [.agency: 1, .openness: 0.5],
        ],
        // Q4: expressiveness is how much feeling shows (reactivity) and how warmly (communion).
        .emotionalExpressiveness: [
            "reserved": [.reactivity: -0.5],
            "warm": [.communion: 0.5],
            "affectionate": [.communion: 1, .attachmentAvoidance: -0.5],
            "animated": [.reactivity: 1, .valence: 0.5],
        ],
    ]

    /// Voice ids are the linguistic library's. Question 5 carries the most weight (it asks about
    /// style directly), humor less, the spoken voice least.
    public static let voiceWeights: [Questionnaire.QuestionID: [String: [String: Double]]] = [
        .conversationalStyles: [
            // Familiar talk: plain words, or today's easy register.
            "casual": ["plainspoken": 1, "contemporary": 0.75],
            // Thoughtful articulation: considered, exact, or polished.
            "articulate": ["reflective": 1, "analytical": 0.75, "refined": 0.5],
            "playful": ["inventive": 1, "familiar_expressive": 0.75, "contemporary": 0.5],
            "refined": ["refined": 1],
            // Imagery and invention.
            "lyrical": ["literary": 1, "inventive": 0.5],
            // Few words doing a lot: wry understatement, brisk momentum, plain speech.
            "understated": ["wry": 1, "kinetic": 0.75, "plainspoken": 0.5],
            "colloquial": ["colloquial": 1, "familiar_expressive": 0.75, "traditional": 0.5],
        ],
        .humor: [
            "dry": ["wry": 0.5, "refined": 0.25],
            "teasing": ["familiar_expressive": 0.5, "contemporary": 0.25],
            "absurdity": ["inventive": 0.5],
            "wordplay": ["inventive": 0.5, "literary": 0.25],
            "observational": ["wry": 0.5, "plainspoken": 0.25],
            "dark": ["wry": 0.5],
            "situational": ["theatrical": 0.5, "colloquial": 0.25],
            // Little humor favors voices that work by precision and reflection, not jokes.
            "little": ["analytical": 0.5, "reflective": 0.5],
        ],
        // Q7 is about sound more than words, so it only nudges.
        .voice: [
            "soft": ["reflective": 0.25, "familiar_expressive": 0.25],
            "warm": ["contemporary": 0.25, "familiar_expressive": 0.25],
            "rich": ["literary": 0.25, "theatrical": 0.25],
            "measured": ["refined": 0.25, "analytical": 0.25],
            "bright": ["kinetic": 0.25, "inventive": 0.25],
            "relaxed": ["plainspoken": 0.25, "colloquial": 0.25],
        ],
    ]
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
