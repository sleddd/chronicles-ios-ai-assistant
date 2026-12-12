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

/// The library of interests: names, the ways people write them, and what sits next to each, for
/// matching subjects in what they say. And the values every companion holds.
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

    // MARK: Values

    /// Held by every companion, whoever it talks with.
    public static let invariantValues = ["honesty", "intellectual independence"]
}
