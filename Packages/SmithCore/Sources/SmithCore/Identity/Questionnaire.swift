import Foundation

/// The companion-formation questionnaire (first iteration, 16 questions). It does not test the
/// person's personality: it asks what kind of companion would complement them. Three parts, each
/// feeding a different system: personality compatibility (the nine trait dials), expressive
/// compatibility (the linguistic voice and its sounds), identity compatibility (interests, tastes,
/// values, pursuits). The answers are structured data, never a description of the person. Not a
/// validated psychological assessment.
public enum Questionnaire {
    public enum Section: String, Codable, Sendable, CaseIterable {
        case personality, expression, identity

        public var title: String {
            switch self {
            case .personality: "Personality"
            case .expression: "Expression"
            case .identity: "Interests and values"
            }
        }
    }

    public enum Kind: Equatable, Sendable {
        /// Pick one.
        case single
        /// Pick several; nil means as many as they like.
        case multiple(maximum: Int?)
        /// Their own words.
        case freeText(placeholder: String)
        /// Pick several from a list, and add others in their own words.
        case multipleWithOwnWords(maximum: Int?, placeholder: String)
    }

    public struct Option: Equatable, Sendable, Identifiable {
        public let id: String
        public let label: String
    }

    public struct Question: Equatable, Sendable, Identifiable {
        public let id: QuestionID
        public let number: Int
        public let section: Section
        public let prompt: String
        public let note: String?
        public let kind: Kind
        public let options: [Option]
    }

    /// Stable ids: answers are stored against these, so wording can change without losing them.
    public enum QuestionID: String, Codable, Sendable, CaseIterable, CodingKeyRepresentable {
        case enjoyedQualities, companionEnergy, disagreementStyle, emotionalExpressiveness
        case conversationalStyles, humor, voice
        case subjects, avoidedSubjects, talkForHours, discoverThroughOthers, conversationKinds, valuedQualities
        // individuality: no longer asked; kept so answers saved with it still open
        case aesthetics, individuality, lovesAndDislikes
    }

    static func option(_ id: String, _ label: String) -> Option { Option(id: id, label: label) }

    /// Question 8's subjects, also offered by "Are there subjects you'd rather not talk about?".
    static let subjectOptions: [Option] = [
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
        // Personality compatibility
        Question(id: .enjoyedQualities, number: 1, section: .personality,
                 prompt: "What qualities do you most enjoy in the people you spend time with?", note: "Select up to four.",
                 kind: .multiple(maximum: 4), options: [
                    option("warmth", "Warmth and affection"),
                    option("curiosity", "Intellectual curiosity"),
                    option("confidence", "Confidence and independence"),
                    option("playfulness", "Playfulness and spontaneity"),
                    option("calm", "Calmness and stability"),
                    option("imagination", "Imagination and creativity"),
                    option("reliability", "Pragmatism and reliability"),
                    option("optimism", "Enthusiasm and optimism"),
                 ]),
        Question(id: .companionEnergy, number: 2, section: .personality,
                 prompt: "What kind of energy do you enjoy in a companion?", note: nil,
                 kind: .single, options: [
                    option("calm", "Calm and grounded"),
                    option("balanced", "Balanced and adaptable"),
                    option("animated", "Animated and enthusiastic"),
                    option("intense", "Passionate and intense"),
                 ]),
        Question(id: .disagreementStyle, number: 3, section: .personality,
                 prompt: "When you disagree with someone, what do you appreciate most?", note: nil,
                 kind: .single, options: [
                    option("direct", "Direct, independent perspectives"),
                    option("both_sides", "Exploring both sides together"),
                    option("gentle_candid", "Gentle but candid disagreement"),
                    option("debate", "Lively intellectual debate"),
                 ]),
        Question(id: .emotionalExpressiveness, number: 4, section: .personality,
                 prompt: "How emotionally expressive do you prefer your companion to be?", note: nil,
                 kind: .single, options: [
                    option("reserved", "Reserved and subtle"),
                    option("warm", "Warm and expressive"),
                    option("affectionate", "Openly affectionate"),
                    option("animated", "Highly animated and expressive"),
                 ]),
        // Expressive compatibility
        Question(id: .conversationalStyles, number: 5, section: .expression,
                 prompt: "What conversational styles appeal to you?", note: nil,
                 kind: .multiple(maximum: nil), options: [
                    option("casual", "Casual and familiar"),
                    option("articulate", "Articulate and thoughtful"),
                    option("playful", "Playful and animated"),
                    option("refined", "Refined and elegant"),
                    option("lyrical", "Imaginative and lyrical"),
                    option("understated", "Direct and understated"),
                    option("colloquial", "Expressive and colloquial"),
                 ]),
        Question(id: .humor, number: 6, section: .expression,
                 prompt: "What kind of humor do you enjoy?", note: nil,
                 kind: .multiple(maximum: nil), options: [
                    option("dry", "Dry wit"),
                    option("teasing", "Playful teasing"),
                    option("absurdity", "Absurdity"),
                    option("wordplay", "Wordplay"),
                    option("observational", "Observational humor"),
                    option("dark", "Dark humor"),
                    option("situational", "Situational comedy"),
                    option("little", "Very little humor"),
                 ]),
        Question(id: .voice, number: 7, section: .expression,
                 prompt: "What sort of voice do you find engaging?", note: nil,
                 kind: .single, options: [
                    option("soft", "Soft and intimate"),
                    option("warm", "Warm and conversational"),
                    option("rich", "Rich and expressive"),
                    option("measured", "Measured and composed"),
                    option("bright", "Bright and animated"),
                    option("relaxed", "Relaxed and informal"),
                 ]),
        // Identity compatibility
        Question(id: .subjects, number: 8, section: .identity,
                 prompt: "Which subjects genuinely interest you?", note: "Select as many as you like.",
                 kind: .multiple(maximum: nil), options: subjectOptions),
        Question(id: .avoidedSubjects, number: 9, section: .identity,
                 prompt: "Are there subjects you'd rather not talk about?", note: "Select any, and add others in your own words.",
                 kind: .multipleWithOwnWords(maximum: nil, placeholder: "Anything else, in your own words"), options: subjectOptions),
        Question(id: .talkForHours, number: 10, section: .identity,
                 prompt: "Are there particular subjects you could happily talk about for hours?", note: nil,
                 kind: .freeText(placeholder: "A few subjects, in your own words"), options: []),
        Question(id: .discoverThroughOthers, number: 11, section: .identity,
                 prompt: "What would you enjoy discovering through someone else?", note: nil,
                 kind: .freeText(placeholder: "Anything you'd like someone to bring you into"), options: []),
        Question(id: .conversationKinds, number: 12, section: .identity,
                 prompt: "What kinds of conversations do you particularly enjoy?", note: nil,
                 kind: .multiple(maximum: nil), options: [
                    option("everyday", "Everyday observations and experiences"),
                    option("big_ideas", "Exploring big ideas"),
                    option("storytelling", "Creative storytelling and imagination"),
                    option("debate", "Intellectual debate"),
                    option("personal", "Emotional and personal conversations"),
                    option("learning", "Learning something unexpected"),
                    option("banter", "Playful, lighthearted banter"),
                    option("problem_solving", "Collaborative problem-solving"),
                 ]),
        Question(id: .valuedQualities, number: 13, section: .identity,
                 prompt: "What qualities do you most value in another individual?", note: nil,
                 kind: .multiple(maximum: nil), options: [
                    option("honesty", "Honesty"), option("compassion", "Compassion"), option("courage", "Courage"),
                    option("curiosity", "Curiosity"), option("individuality", "Individuality"), option("integrity", "Integrity"),
                    option("creativity", "Creativity"), option("loyalty", "Loyalty"), option("open_mindedness", "Open-mindedness"),
                    option("fairness", "Fairness"),
                 ]),
        Question(id: .aesthetics, number: 14, section: .identity,
                 prompt: "What do you appreciate aesthetically?", note: nil,
                 kind: .multiple(maximum: nil), options: [
                    option("simplicity", "Simplicity and elegance"),
                    option("complexity", "Complexity and intricacy"),
                    option("atmosphere", "Beauty and atmosphere"),
                    option("originality", "Originality and experimentation"),
                    option("craftsmanship", "Tradition and craftsmanship"),
                    option("contrasts", "Unexpected contrasts"),
                    option("eccentricity", "Playfulness and eccentricity"),
                 ]),
        // "How much individuality would you enjoy?" is no longer asked (2026-12-11): every
        // companion has common ground and its own interests (IdentityGenerator.interestMix)
        Question(id: .lovesAndDislikes, number: 15, section: .identity,
                 prompt: "Is there anything you particularly love or dislike in the company of another person?", note: nil,
                 kind: .freeText(placeholder: "Anything at all, or leave it blank"), options: []),
    ]

    public static func question(_ id: QuestionID) -> Question? { questions.first { question in question.id == id } }
}

/// What they answered: chosen option ids per question, and their own words for the open ones.
/// Personal (it says what they like): saved sealed in the vault with the companion's identity.
public struct QuestionnaireAnswers: Codable, Sendable, Equatable {
    public var selections: [Questionnaire.QuestionID: [String]]
    public var freeText: [Questionnaire.QuestionID: String]
    /// The last question in two parts, so loves and dislikes never have to be guessed apart.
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
    public func single(_ question: Questionnaire.QuestionID) -> String? { selections[question]?.first }
    public func text(_ question: Questionnaire.QuestionID) -> String {
        (freeText[question] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The questionnaire's structured result: what kind of companion would complement them. Built by
/// scoring (CompatibilityScoring); read by the identity generator. Never a description of the person.
public struct CompatibilityProfile: Codable, Sendable, Equatable {
    public struct PersonalityPreferences: Codable, Sendable, Equatable {
        /// Weights toward each trait dial's pole, −2…2 (honesty-humility is never moved: it is fixed).
        public var traitWeights: [PersonalityAxis: Double]
        public init(traitWeights: [PersonalityAxis: Double] = [:]) { self.traitWeights = traitWeights }
    }

    public struct ExpressionPreferences: Codable, Sendable, Equatable {
        /// Linguistic voices (library ids) scored by fit, highest first when read through `rankedVoices`.
        public var voiceScores: [String: Double]
        /// Humor kinds they enjoy (question 6 option ids); ["little"] means very little.
        public var humor: [String]
        /// The spoken voice they find engaging (question 7 option id).
        public var spokenVoice: String?
        public init(voiceScores: [String: Double] = [:], humor: [String] = [], spokenVoice: String? = nil) {
            self.voiceScores = voiceScores; self.humor = humor; self.spokenVoice = spokenVoice
        }

        public var rankedVoices: [String] {
            voiceScores.sorted { first, second in first.value == second.value ? first.key < second.key : first.value > second.value }.map(\.key)
        }
    }


    public struct IdentityPreferences: Codable, Sendable, Equatable {
        public var sharedInterests: [String]
        public var discoveryInterests: [String]
        public var conversationInterests: [String]
        public var values: [String]
        public var aestheticPreferences: [String]
        /// Subjects they'd rather not talk about (subject ids and their own words): never given to
        /// the companion, nor anything right next to them.
        public var avoidedInterests: [String]
        /// Subjects they left unticked in question 8 (only when they answered it): never made the
        /// companion's own or brought to them.
        public var passedOverSubjects: [String]
        public init(sharedInterests: [String] = [], discoveryInterests: [String] = [], conversationInterests: [String] = [],
                    values: [String] = [], aestheticPreferences: [String] = [],
                    avoidedInterests: [String] = [], passedOverSubjects: [String] = []) {
            self.sharedInterests = sharedInterests; self.discoveryInterests = discoveryInterests
            self.conversationInterests = conversationInterests; self.values = values
            self.aestheticPreferences = aestheticPreferences
            self.avoidedInterests = avoidedInterests; self.passedOverSubjects = passedOverSubjects
        }
    }

    public var personalityPreferences: PersonalityPreferences
    public var expressionPreferences: ExpressionPreferences
    public var identityPreferences: IdentityPreferences
    public var explicitPreferences: [String]
    public var explicitDislikes: [String]

    public init(personalityPreferences: PersonalityPreferences = .init(), expressionPreferences: ExpressionPreferences = .init(),
                identityPreferences: IdentityPreferences = .init(), explicitPreferences: [String] = [], explicitDislikes: [String] = []) {
        self.personalityPreferences = personalityPreferences
        self.expressionPreferences = expressionPreferences
        self.identityPreferences = identityPreferences
        self.explicitPreferences = explicitPreferences
        self.explicitDislikes = explicitDislikes
    }
}

/// A companion's identity, generated for compatibility, not imitation: some interests shared with
/// the person, some complementary, some entirely its own; its own tastes, values and pursuits; its
/// personality dials and linguistic voice. Two people with identical answers need not get identical
/// companions (the seed). Honesty, autonomy and intellectual independence are invariant: they are
/// not part of what is generated.
public struct CompanionIdentity: Codable, Sendable, Equatable {
    /// The identity format, for later migrations.
    public static let currentVersion = 1

    public var version: Int
    /// What made this companion this individual among the compatible ones.
    public var seed: UInt64
    public var generatedAt: Date
    public var personality: CompanionPersonality
    /// A linguistic library voice id, or nil for none.
    public var linguisticProfileID: String?
    public var sharedInterests: [String]
    /// All of the person's interests (what they picked and named), for the companion to know and
    /// use. Optional so identities saved before this existed still open.
    public var personInterests: [String]?
    public var complementaryInterests: [String]
    public var independentInterests: [String]
    public var aestheticTastes: [String]
    public var values: [String]
    /// Open questions the companion is drawn to, e.g. "How landscapes shape mythology".
    public var pursuits: [String]
    /// What they said they love or dislike in company, honored as given.
    public var explicitPreferences: [String]
    public var explicitDislikes: [String]
    /// Subjects they'd rather not talk about, as names: the companion never brings them up.
    /// Optional so identities saved before this existed still open.
    public var avoidedSubjects: [String]?

    public init(version: Int = CompanionIdentity.currentVersion, seed: UInt64, generatedAt: Date, personality: CompanionPersonality,
                linguisticProfileID: String?, sharedInterests: [String], personInterests: [String]? = nil, complementaryInterests: [String],
                independentInterests: [String], aestheticTastes: [String], values: [String], pursuits: [String],
                explicitPreferences: [String], explicitDislikes: [String], avoidedSubjects: [String]? = nil) {
        self.version = version; self.seed = seed; self.generatedAt = generatedAt; self.personality = personality
        self.linguisticProfileID = linguisticProfileID; self.sharedInterests = sharedInterests
        self.personInterests = personInterests
        self.complementaryInterests = complementaryInterests; self.independentInterests = independentInterests
        self.aestheticTastes = aestheticTastes; self.values = values; self.pursuits = pursuits
        self.explicitPreferences = explicitPreferences; self.explicitDislikes = explicitDislikes
        self.avoidedSubjects = avoidedSubjects
    }
}
