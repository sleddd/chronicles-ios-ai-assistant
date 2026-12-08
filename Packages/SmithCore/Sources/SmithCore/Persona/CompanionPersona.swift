import Foundation

/// Expression choices for the same companion. Raw values are saved settings.
/// Playful & Candid is the default and comes first; the order is how Settings lists them.
public enum CompanionPersona: String, CaseIterable, Sendable, Codable {
    /// Saved as "puter": it was first called Puter J.
    case playfulCandid = "puter"
    /// Saved as "smith": it was first called Smith.
    case calmPerceptive = "smith"
    /// Saved as "enterprise": it was first called Enterprise Computer.
    case calmEfficient = "enterprise"
    case warmPeer = "warm_peer"
    case groundedGuide = "grounded_guide"
    case efficientAssistant = "efficient_assistant"
    case curiousCollaborator = "curious_collaborator"
    case wittySidekick = "witty_sidekick"

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        if value == "puterJ" || value == "puterK" { self = .playfulCandid }
        else if value == "none" { self = .playfulCandid }
        else if let profile = Self(rawValue: value) { self = profile }
        else {
            print("Unknown Smith expression profile. Using the default.")
            self = .playfulCandid
        }
    }

    public var definition: ExpressionProfile { ExpressionRegistry.bundled.profile(id: rawValue) }
    public var label: String { definition.displayName }
    public var card: PersonaCard { definition.card }
}

public struct ExpressionProfile: Codable, Sendable {
    public let id: String
    public let version: Int
    public let displayName: String
    public let description: String
    let markdownResource: String
    public let card: PersonaCard

    enum CodingKeys: String, CodingKey {
        case id, version, displayName, description, markdownResource
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        version = try values.decode(Int.self, forKey: .version)
        displayName = try values.decode(String.self, forKey: .displayName)
        description = try values.decode(String.self, forKey: .description)
        markdownResource = try values.decode(String.self, forKey: .markdownResource)
        guard let url = Bundle.module.url(forResource: markdownResource, withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ExpressionRegistry.ValidationError.invalidRegistry
        }
        card = PersonaCard(markdown: text)
    }
}

public struct ExpressionRegistry: Decodable, Sendable {
    public let schemaVersion: Int
    public let profiles: [ExpressionProfile]

    public static let bundled: ExpressionRegistry = {
        guard let url = Bundle.module.url(forResource: "ExpressionProfiles", withExtension: "json"),
              let data = try? Data(contentsOf: url), let registry = try? load(data) else {
            preconditionFailure("The bundled Smith expression registry is missing or invalid.")
        }
        return registry
    }()

    public static func load(_ data: Data) throws -> ExpressionRegistry {
        let registry = try JSONDecoder().decode(Self.self, from: data)
        let ids = registry.profiles.map(\.id)
        guard registry.schemaVersion == 1,
              Set(ids) == Set(CompanionPersona.allCases.map(\.rawValue)),
              Set(ids).count == ids.count else { throw ValidationError.invalidRegistry }
        guard registry.profiles.allSatisfy({
            $0.version == 1 && !$0.displayName.isEmpty && !$0.description.isEmpty && !$0.card.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else { throw ValidationError.invalidRegistry }
        return registry
    }

    public func profile(id: String) -> ExpressionProfile {
        profiles.first { $0.id == id } ?? profiles.first { $0.id == "puter" }!
    }

    public enum ValidationError: Error { case invalidRegistry }
}
