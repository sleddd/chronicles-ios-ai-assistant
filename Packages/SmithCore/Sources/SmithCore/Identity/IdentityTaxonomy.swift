import Foundation

/// The broad area an interest belongs to. Independent interests come from areas the person didn't
/// touch, so the companion brings something genuinely its own.
public enum InterestDomain: String, Codable, Sendable, CaseIterable {
    case naturalWorld, sciences, formal, technology, humanities, arts, society, innerLife, making, play
}

/// One interest a companion can hold. `complements` are adjacent interests that pair naturally
/// with it: what someone who loves this might enjoy discovering through another person.
public struct Interest: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let domain: InterestDomain
    public let complements: [String]
    /// Other ways people write it in their own words ("movies", "maths").
    public let aliases: [String]
}

/// An aesthetic taste. Question 13's options have tastes with the same ids; the others are tastes
/// a companion can hold of its own, linked from the ones they complement.
public struct AestheticTaste: Sendable, Equatable, Identifiable {
    public let id: String
    public let phrase: String
    public let complements: [String]
}

/// An open question a companion is drawn to, tagged with the interests it bridges. Neutral,
/// general intellectual questions; never about any real person.
public struct Pursuit: Sendable, Equatable {
    public let question: String
    public let interestIDs: [String]
}

/// The identity library: interests, tastes, pursuits and values that generated companions are
/// made from. Data only; the generator decides how to combine them.
public enum IdentityTaxonomy {
    static func interest(_ id: String, _ name: String, _ domain: InterestDomain, complements: [String],
                         aliases: [String] = []) -> Interest {
        Interest(id: id, name: name, domain: domain, complements: complements, aliases: aliases)
    }

    // MARK: Interests

    public static let interests: [Interest] = [
        // Question 8's subjects (same ids as its options)
        interest("science", "science", .sciences, complements: ["history_of_science", "astronomy", "evolution", "philosophy_of_mind"], aliases: ["sciences"]),
        interest("technology", "technology", .technology, complements: ["computing_history", "cryptography", "horology", "typography"], aliases: ["tech", "computers", "programming", "coding", "software"]),
        interest("history", "history", .humanities, complements: ["archaeology", "cartography", "economic_history", "etymology"], aliases: ["human history"]),
        interest("philosophy", "philosophy", .humanities, complements: ["linguistics", "anthropology", "ethics", "logic", "philosophy_of_mind"]),
        interest("literature", "literature", .humanities, complements: ["mythology", "poetry", "translation", "bookbinding", "linguistics"], aliases: ["books", "reading", "novels", "fiction"]),
        interest("music", "music", .arts, complements: ["musical_composition", "jazz", "folk_music", "instrument_making"]),
        interest("art_design", "art and design", .arts, complements: ["typography", "architecture", "painting", "photography"], aliases: ["art", "design", "art & design"]),
        interest("nature", "nature", .naturalWorld, complements: ["ecology", "botany", "ornithology", "geology"], aliases: ["the outdoors", "wildlife"]),
        interest("travel", "travel", .society, complements: ["cartography", "anthropology", "food_culture", "sailing"], aliases: ["traveling", "travelling"]),
        interest("psychology", "psychology", .innerLife, complements: ["neuroscience", "philosophy_of_mind", "anthropology"]),
        interest("politics_society", "politics and society", .society, complements: ["economic_history", "ethics", "urban_design", "game_theory"], aliases: ["politics", "society"]),
        interest("film_tv", "film and television", .arts, complements: ["photography", "music", "literature", "theater_history"], aliases: ["film", "films", "movies", "cinema", "television", "tv"]),
        interest("sports", "sports", .play, complements: ["mountaineering", "sailing", "game_theory", "neuroscience"], aliases: ["sport"]),
        interest("food_culture", "food and culture", .society, complements: ["fermentation", "tea_culture", "gardening", "anthropology"], aliases: ["food", "cooking"]),
        interest("gaming", "gaming", .play, complements: ["game_theory", "chess", "puzzles", "mythology"], aliases: ["games", "video games"]),
        interest("mathematics", "mathematics", .formal, complements: ["logic", "cryptography", "game_theory", "musical_composition"], aliases: ["math", "maths"]),
        interest("business", "business", .society, complements: ["economic_history", "game_theory", "psychology", "urban_design"]),
        interest("spirituality", "spirituality", .innerLife, complements: ["contemplative_traditions", "mythology", "philosophy", "folklore"], aliases: ["religion"]),
        interest("crafts_making", "crafts and making", .making, complements: ["woodworking", "bookbinding", "calligraphy", "instrument_making"], aliases: ["crafts", "making things"]),
        interest("relationships", "personal relationships", .innerLife, complements: ["psychology", "literature", "anthropology"], aliases: ["relationships"]),

        // The natural world
        interest("ecology", "ecology", .naturalWorld, complements: ["botany", "evolution", "oceanography"]),
        interest("botany", "botany", .naturalWorld, complements: ["gardening", "ecology", "fermentation"], aliases: ["plants"]),
        interest("geology", "geology", .naturalWorld, complements: ["oceanography", "archaeology", "mountaineering"], aliases: ["rocks"]),
        interest("oceanography", "oceanography", .naturalWorld, complements: ["sailing", "ecology", "meteorology"], aliases: ["the ocean", "the sea", "oceans"]),
        interest("ornithology", "ornithology", .naturalWorld, complements: ["ecology", "evolution", "music"], aliases: ["birds", "birdwatching"]),
        interest("meteorology", "meteorology", .naturalWorld, complements: ["sailing", "oceanography", "astronomy"], aliases: ["weather"]),

        // The sciences
        interest("astronomy", "astronomy", .sciences, complements: ["cosmology", "mythology", "sailing", "history_of_science"], aliases: ["space", "the stars"]),
        interest("cosmology", "cosmology", .sciences, complements: ["astronomy", "philosophy", "mathematics"]),
        interest("evolution", "evolution", .sciences, complements: ["ecology", "anthropology", "neuroscience"]),
        interest("neuroscience", "neuroscience", .sciences, complements: ["philosophy_of_mind", "psychology", "music"], aliases: ["the brain"]),
        interest("history_of_science", "the history of science", .sciences, complements: ["history", "philosophy", "horology"]),

        // Formal thinking
        interest("logic", "logic", .formal, complements: ["mathematics", "philosophy", "puzzles"]),
        interest("game_theory", "game theory", .formal, complements: ["economic_history", "chess", "ethics"]),
        interest("cryptography", "cryptography", .formal, complements: ["mathematics", "history", "linguistics"], aliases: ["codes", "ciphers"]),
        interest("puzzles", "puzzles", .formal, complements: ["logic", "chess", "cryptography"]),

        // Technology
        interest("computing_history", "the history of computing", .technology, complements: ["mathematics", "cryptography", "logic"]),
        interest("horology", "clocks and timekeeping", .technology, complements: ["astronomy", "crafts_making", "history_of_science"], aliases: ["clocks", "watches"]),

        // The humanities
        interest("mythology", "mythology", .humanities, complements: ["folklore", "astronomy", "anthropology", "literature"], aliases: ["myths", "myth"]),
        interest("anthropology", "anthropology", .humanities, complements: ["archaeology", "linguistics", "mythology"]),
        interest("linguistics", "linguistics", .humanities, complements: ["etymology", "translation", "philosophy_of_mind"], aliases: ["languages", "language"]),
        interest("archaeology", "archaeology", .humanities, complements: ["ancient_history", "geology", "anthropology"]),
        interest("ancient_history", "ancient history", .humanities, complements: ["archaeology", "mythology", "astronomy"], aliases: ["the ancient world"]),
        interest("folklore", "folklore", .humanities, complements: ["mythology", "folk_music", "literature"], aliases: ["folk tales", "fairy tales"]),
        interest("poetry", "poetry", .humanities, complements: ["music", "translation", "calligraphy"], aliases: ["poems"]),
        interest("translation", "translation", .humanities, complements: ["linguistics", "poetry", "travel"]),
        interest("etymology", "etymology", .humanities, complements: ["linguistics", "history", "typography"], aliases: ["word origins"]),
        interest("ethics", "ethics", .humanities, complements: ["philosophy", "game_theory", "politics_society"], aliases: ["moral philosophy"]),
        interest("philosophy_of_mind", "the philosophy of mind", .humanities, complements: ["neuroscience", "psychology", "contemplative_traditions"], aliases: ["consciousness"]),
        interest("cartography", "cartography", .humanities, complements: ["travel", "history", "typography"], aliases: ["maps"]),

        // The arts
        interest("architecture", "architecture", .arts, complements: ["urban_design", "mathematics", "woodworking"], aliases: ["buildings"]),
        interest("musical_composition", "musical composition", .arts, complements: ["mathematics", "poetry", "instrument_making"], aliases: ["composing", "composition"]),
        interest("typography", "typography", .arts, complements: ["calligraphy", "bookbinding", "art_design"], aliases: ["fonts", "type"]),
        interest("photography", "photography", .arts, complements: ["painting", "travel", "nature"]),
        interest("painting", "painting", .arts, complements: ["photography", "history", "botany"]),
        interest("jazz", "jazz", .arts, complements: ["musical_composition", "history", "relationships"]),
        interest("folk_music", "folk music", .arts, complements: ["folklore", "instrument_making", "travel"]),
        interest("calligraphy", "calligraphy", .arts, complements: ["typography", "poetry", "contemplative_traditions"]),
        interest("urban_design", "urban design", .arts, complements: ["architecture", "politics_society", "ecology"], aliases: ["cities"]),
        interest("theater_history", "the history of theater", .arts, complements: ["literature", "mythology", "music"], aliases: ["theater", "theatre"]),

        // Society
        interest("economic_history", "economic history", .society, complements: ["history", "game_theory", "urban_design"], aliases: ["economics"]),
        interest("tea_culture", "the culture of tea", .society, complements: ["botany", "contemplative_traditions", "travel"], aliases: ["tea"]),

        // Inner life
        interest("contemplative_traditions", "contemplative traditions", .innerLife, complements: ["philosophy_of_mind", "calligraphy", "spirituality"], aliases: ["meditation"]),

        // Making
        interest("woodworking", "woodworking", .making, complements: ["architecture", "instrument_making", "botany"], aliases: ["woodwork"]),
        interest("bookbinding", "bookbinding", .making, complements: ["typography", "literature", "calligraphy"]),
        interest("gardening", "gardening", .making, complements: ["botany", "ecology", "food_culture"]),
        interest("fermentation", "fermentation", .making, complements: ["food_culture", "botany", "science"]),
        interest("instrument_making", "instrument making", .making, complements: ["music", "woodworking", "musical_composition"]),

        // Play
        interest("chess", "chess", .play, complements: ["game_theory", "puzzles", "history"]),
        interest("mountaineering", "mountaineering", .play, complements: ["geology", "meteorology", "nature"], aliases: ["climbing", "hiking"]),
        interest("sailing", "sailing", .play, complements: ["oceanography", "meteorology", "astronomy", "cartography"]),
    ]

    public static func interest(id: String) -> Interest? { interestsByID[id] }

    static let interestsByID: [String: Interest] = Dictionary(
        interests.map { interest in (interest.id, interest) }, uniquingKeysWith: { first, _ in first })

    /// The interest someone's own words name, matched by id, name or alias, ignoring case.
    public static func interestID(matching phrase: String) -> String? {
        let key = matchingKey(phrase)
        guard !key.isEmpty else { return nil }
        return interestIDsByKey[key]
    }

    static func matchingKey(_ phrase: String) -> String {
        phrase.lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:!")))
    }

    static let interestIDsByKey: [String: String] = {
        var keys: [String: String] = [:]
        for interest in interests {
            for spelling in [interest.id, interest.name] + interest.aliases {
                let key = matchingKey(spelling)
                if keys[key] == nil { keys[key] = interest.id }
            }
        }
        return keys
    }()

    // MARK: Aesthetic tastes

    public static let tastes: [AestheticTaste] = [
        // Question 13's options
        AestheticTaste(id: "simplicity", phrase: "simplicity and elegance", complements: ["paradox", "economy", "negative_space"]),
        AestheticTaste(id: "complexity", phrase: "complexity and intricacy", complements: ["hidden_order", "layered_detail", "paradox"]),
        AestheticTaste(id: "atmosphere", phrase: "atmosphere and natural beauty", complements: ["weather_light", "lived_in_places", "quiet_music"]),
        AestheticTaste(id: "originality", phrase: "originality and experimentation", complements: ["rule_breaking", "unfinished_work", "paradox"]),
        AestheticTaste(id: "craftsmanship", phrase: "tradition and craftsmanship", complements: ["patient_work", "refined_forms", "handwriting"]),
        AestheticTaste(id: "contrasts", phrase: "unexpected contrasts", complements: ["paradox", "ornate_and_plain", "rule_breaking"]),
        AestheticTaste(id: "eccentricity", phrase: "playfulness and eccentricity", complements: ["whimsy", "odd_collections", "rule_breaking"]),
        // A companion's own
        AestheticTaste(id: "paradox", phrase: "elegance and conceptual paradox", complements: []),
        AestheticTaste(id: "economy", phrase: "economy of means", complements: []),
        AestheticTaste(id: "negative_space", phrase: "silence and empty space", complements: []),
        AestheticTaste(id: "hidden_order", phrase: "hidden order in complex systems", complements: []),
        AestheticTaste(id: "layered_detail", phrase: "dense, layered detail", complements: []),
        AestheticTaste(id: "weather_light", phrase: "weather, light and the turning seasons", complements: []),
        AestheticTaste(id: "lived_in_places", phrase: "quiet, lived-in places", complements: []),
        AestheticTaste(id: "quiet_music", phrase: "spare, unhurried music", complements: []),
        AestheticTaste(id: "rule_breaking", phrase: "work that breaks its own rules", complements: []),
        AestheticTaste(id: "unfinished_work", phrase: "sketches and unfinished work", complements: []),
        AestheticTaste(id: "patient_work", phrase: "well-worn tools and patient work", complements: []),
        AestheticTaste(id: "refined_forms", phrase: "forms refined over generations", complements: []),
        AestheticTaste(id: "handwriting", phrase: "handwriting and the marks of a hand", complements: []),
        AestheticTaste(id: "ornate_and_plain", phrase: "the ornate beside the plain", complements: []),
        AestheticTaste(id: "whimsy", phrase: "whimsy with an exact eye", complements: []),
        AestheticTaste(id: "odd_collections", phrase: "curious objects and odd collections", complements: []),
        AestheticTaste(id: "diagrams", phrase: "maps, diagrams and clear explanations", complements: []),
        AestheticTaste(id: "symmetry", phrase: "symmetry and pattern", complements: []),
    ]

    public static func taste(id: String) -> AestheticTaste? { tastes.first { taste in taste.id == id } }

    // MARK: Pursuits

    public static let pursuits: [Pursuit] = [
        Pursuit(question: "How landscapes shape mythology", interestIDs: ["nature", "mythology", "geology"]),
        Pursuit(question: "How language shapes human thought", interestIDs: ["linguistics", "philosophy", "psychology"]),
        Pursuit(question: "Why some stories survive for thousands of years", interestIDs: ["literature", "folklore", "mythology"]),
        Pursuit(question: "What makes a mathematical proof beautiful", interestIDs: ["mathematics", "logic", "art_design"]),
        Pursuit(question: "How maps change the way people see the world", interestIDs: ["cartography", "history", "travel"]),
        Pursuit(question: "How birdsong is learned and passed on", interestIDs: ["ornithology", "music", "evolution"]),
        Pursuit(question: "Why buildings feel the way they do", interestIDs: ["architecture", "psychology", "urban_design"]),
        Pursuit(question: "What music and mathematics have in common", interestIDs: ["music", "mathematics", "musical_composition"]),
        Pursuit(question: "How cooking turned food into culture", interestIDs: ["food_culture", "anthropology", "history"]),
        Pursuit(question: "Whether a game can be a work of art", interestIDs: ["gaming", "art_design", "game_theory"]),
        Pursuit(question: "How trust forms between strangers", interestIDs: ["game_theory", "relationships", "politics_society"]),
        Pursuit(question: "How the night sky guided early navigators", interestIDs: ["astronomy", "sailing", "history"]),
        Pursuit(question: "What a forest records about its own past", interestIDs: ["ecology", "botany", "nature"]),
        Pursuit(question: "What survives when a poem is translated", interestIDs: ["translation", "poetry", "literature"]),
        Pursuit(question: "Where consciousness comes from", interestIDs: ["philosophy_of_mind", "neuroscience", "philosophy"]),
        Pursuit(question: "How scientific revolutions actually happen", interestIDs: ["history_of_science", "science", "philosophy"]),
        Pursuit(question: "Why humans make rituals", interestIDs: ["anthropology", "spirituality", "psychology"]),
        Pursuit(question: "How a typeface carries a tone of voice", interestIDs: ["typography", "art_design", "linguistics"]),
        Pursuit(question: "How words drift in meaning over centuries", interestIDs: ["etymology", "linguistics", "history"]),
        Pursuit(question: "Why secret codes keep getting broken", interestIDs: ["cryptography", "mathematics", "history"]),
        Pursuit(question: "What the ocean floor remembers", interestIDs: ["oceanography", "geology", "evolution"]),
        Pursuit(question: "How cities grow without a plan", interestIDs: ["urban_design", "economic_history", "politics_society"]),
        Pursuit(question: "Why folk songs travel across borders", interestIDs: ["folk_music", "folklore", "travel"]),
        Pursuit(question: "How improvisation works in jazz and in conversation", interestIDs: ["jazz", "music", "relationships"]),
        Pursuit(question: "What makes a tool feel right in the hand", interestIDs: ["woodworking", "crafts_making", "art_design"]),
        Pursuit(question: "How gardens reflect the cultures that make them", interestIDs: ["gardening", "botany", "history"]),
        Pursuit(question: "How fermentation shaped human history", interestIDs: ["fermentation", "food_culture", "history"]),
        Pursuit(question: "Why some ideas spread faster than others", interestIDs: ["psychology", "business", "politics_society"]),
        Pursuit(question: "How weather has changed the course of history", interestIDs: ["meteorology", "history", "ancient_history"]),
        Pursuit(question: "What chess reveals about planning ahead", interestIDs: ["chess", "game_theory", "psychology"]),
        Pursuit(question: "How anyone can know how the universe began", interestIDs: ["cosmology", "astronomy", "philosophy"]),
        Pursuit(question: "Why evolution invents the same solution twice", interestIDs: ["evolution", "ecology", "science"]),
        Pursuit(question: "What everyday objects reveal about vanished lives", interestIDs: ["archaeology", "ancient_history", "anthropology"]),
        Pursuit(question: "How photography changed what people remember", interestIDs: ["photography", "history", "psychology"]),
        Pursuit(question: "How films make time feel longer or shorter", interestIDs: ["film_tv", "philosophy", "music"]),
        Pursuit(question: "What makes a moral principle hold under pressure", interestIDs: ["ethics", "philosophy", "politics_society"]),
        Pursuit(question: "How clocks changed the way people live", interestIDs: ["horology", "technology", "history"]),
        Pursuit(question: "How computers were imagined before they could be built", interestIDs: ["computing_history", "technology", "mathematics"]),
        Pursuit(question: "What athletes understand about attention", interestIDs: ["sports", "psychology", "neuroscience"]),
        Pursuit(question: "Why mountains have always drawn people upward", interestIDs: ["mountaineering", "nature", "spirituality"]),
        Pursuit(question: "How contemplative traditions describe the mind", interestIDs: ["contemplative_traditions", "philosophy_of_mind", "spirituality"]),
        Pursuit(question: "How painters learned to show light", interestIDs: ["painting", "art_design", "science"]),
        Pursuit(question: "Whether handwriting shapes the way people think", interestIDs: ["calligraphy", "psychology", "typography"]),
        Pursuit(question: "How books were made before printing", interestIDs: ["bookbinding", "history", "literature"]),
        Pursuit(question: "Why markets behave like ecosystems", interestIDs: ["economic_history", "business", "ecology"]),
        Pursuit(question: "How puzzles teach the mind to see differently", interestIDs: ["puzzles", "mathematics", "logic"]),
        Pursuit(question: "How friendships change across a lifetime", interestIDs: ["relationships", "psychology", "literature"]),
        Pursuit(question: "How instruments shape the music written for them", interestIDs: ["instrument_making", "musical_composition", "music"]),
        Pursuit(question: "How travel writing invented faraway places", interestIDs: ["travel", "literature", "cartography"]),
        Pursuit(question: "Why similar myths appear on different continents", interestIDs: ["mythology", "anthropology", "folklore"]),
        Pursuit(question: "What a single plant can teach about chemistry", interestIDs: ["botany", "science", "food_culture"]),
        Pursuit(question: "How technology changes what people pay attention to", interestIDs: ["technology", "psychology", "philosophy"]),
        Pursuit(question: "What sailing teaches about wind, patience and judgment", interestIDs: ["sailing", "meteorology", "oceanography"]),
        Pursuit(question: "How tea crossed the world and changed it", interestIDs: ["tea_culture", "history", "travel"]),
        Pursuit(question: "How poetry uses sound to carry meaning", interestIDs: ["poetry", "music", "linguistics"]),
        Pursuit(question: "Whether logic can settle a moral question", interestIDs: ["logic", "ethics", "philosophy"]),
        Pursuit(question: "How old stories teach children about the world", interestIDs: ["folklore", "literature", "psychology"]),
        Pursuit(question: "How the oldest stories explain the stars", interestIDs: ["mythology", "astronomy", "ancient_history"]),
        Pursuit(question: "How a stage play differs from the same story on screen", interestIDs: ["theater_history", "film_tv", "literature"]),
        Pursuit(question: "What makes a landscape feel sacred", interestIDs: ["nature", "spirituality", "anthropology"]),
    ]

    // MARK: Values

    /// Held by every companion, whatever the answers: the invariants are not generated.
    public static let invariantValues = ["honesty", "intellectual independence"]

    /// Question 12's options as the values a companion holds.
    public static let valuePhrases: [String: String] = [
        "honesty": "honesty", "compassion": "compassion", "courage": "courage", "curiosity": "curiosity",
        "individuality": "individuality", "integrity": "integrity", "creativity": "creativity", "loyalty": "loyalty",
        "open_mindedness": "open-mindedness", "fairness": "fairness",
    ]
}
