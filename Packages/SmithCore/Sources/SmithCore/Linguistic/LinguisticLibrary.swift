import Foundation

/// The linguistic personality library (Resources/linguistic_personality_library.json): thirteen
/// voices that differ in how they articulate, never in what Sam judges, feels or values. Stored as
/// application data and versioned on its own, apart from the system prompt. The conversational
/// engine decides what a reply means and how much feeling it carries; the selected voice decides
/// how that is put into words, and, when spoken, how it sounds.
public struct LinguisticLibrary: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var libraryVersion: String
    public var locale: String
    /// The instruction shared by every voice: what the voice governs, and what it doesn't.
    public var sharedInstruction: String
    /// The five situations every voice's examples answer, stored once.
    public var sharedScenarios: [Scenario]
    public var profiles: [Profile]

    public struct Scenario: Codable, Sendable, Equatable {
        public var id: String
        /// What the person says.
        public var user: String
        /// What the reply is doing (the conversational intent), so the example shows articulation,
        /// not a behavior to copy.
        public var intent: String
    }

    public struct Profile: Codable, Sendable, Equatable, Identifiable {
        public var id: String
        public var name: String
        public var order: Int
        /// The voice's primary linguistic mechanism, in a phrase.
        public var mechanism: String
        public var verbal: Verbal
        public var vocal: Guidance
        public var nonverbal: Guidance
        /// The voice written out in full by the owner (its persona, mechanics and reference
        /// examples): sent as it is, in place of the block built from the parts above.
        public var prompt: String? = nil

        public func example(for scenarioID: String) -> Example? {
            verbal.examples.first { example in example.scenarioID == scenarioID }
        }
    }

    public struct Verbal: Codable, Sendable, Equatable {
        /// One or two sentences on the voice's characteristic use of language.
        public var anchor: String
        /// What keeps the voice from turning into a caricature of itself.
        public var constraints: String
        public var examples: [Example]
    }

    public struct Example: Codable, Sendable, Equatable {
        public var scenarioID: String
        public var response: String

        enum CodingKeys: String, CodingKey {
            case scenarioID = "scenario_id"
            case response
        }
    }

    public struct Guidance: Codable, Sendable, Equatable {
        public var guidance: String
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case libraryVersion = "library_version"
        case locale
        case sharedInstruction = "shared_instruction"
        case sharedScenarios = "shared_scenarios"
        case profiles
    }

    /// The voices in the library's own order.
    public var orderedProfiles: [Profile] { profiles.sorted { first, second in first.order < second.order } }

    public func profile(id: String?) -> Profile? {
        guard let id else { return nil }
        return profiles.first { profile in profile.id == id }
    }

    public func scenario(id: String) -> Scenario? {
        sharedScenarios.first { scenario in scenario.id == id }
    }

    /// The library that ships with Smith; nil only if the bundled file is missing or malformed
    /// (then no voice is applied, and replies go out in the model's own words).
    public static let bundled: LinguisticLibrary? = {
        guard let url = Bundle.module.url(forResource: "linguistic_personality_library", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(LinguisticLibrary.self, from: data)
    }()
}
