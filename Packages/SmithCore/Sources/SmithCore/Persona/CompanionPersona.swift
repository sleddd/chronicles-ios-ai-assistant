import Foundation

/// Expression choices for the same persistent companion. Raw values are saved settings.
public enum CompanionPersona: String, CaseIterable, Sendable, Codable {
    case puterJ = "puter"
    case smith
    case enterprise
    case warmPeer = "warm_peer"
    case groundedGuide = "grounded_guide"
    case efficientAssistant = "efficient_assistant"
    case curiousCollaborator = "curious_collaborator"
    case wittySidekick = "witty_sidekick"

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        if value == "puterJ" { self = .puterJ }
        else if value == "none" { self = .smith }
        else if let profile = Self(rawValue: value) { self = profile }
        else {
            print("Unknown Smith expression profile. Using the Smith default.")
            self = .smith
        }
    }

    public var definition: ExpressionProfile { ExpressionRegistry.bundled.profile(id: rawValue) }
    public var label: String { definition.displayName }
    public var summary: String { definition.description }
    public var prompt: String { definition.textDirection }
    public var voiceGuidance: String? { definition.voiceDirection }
    public var spokenDirection: String? { definition.spokenDirection }
}

public struct ExpressionProfile: Codable, Sendable {
    public let id: String
    public let version: Int
    public let displayName: String
    public let description: String
    public let expressiveProfile: String
    public let toneAndStyle: [String]
    public let voiceDirection: String
    public let expressionPrompt: String

    /// Acoustic direction is reserved for requests whose responses will be spoken.
    public var textDirection: String {
        expressionPrompt.components(separatedBy: "\n\nFor spoken delivery,")[0]
    }
    public var spokenDirection: String? {
        guard let start = expressionPrompt.range(of: "For spoken delivery,") else { return nil }
        return String(expressionPrompt[start.lowerBound...])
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
              Set(ids).count == ids.count,
              registry.profiles.allSatisfy({ profile in
                  profile.version == 1 && !profile.expressionPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && !profile.displayName.isEmpty && !profile.expressiveProfile.isEmpty && !profile.description.isEmpty
                      && !profile.textDirection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && !profile.toneAndStyle.isEmpty && !profile.voiceDirection.isEmpty
              }) else { throw ValidationError.invalidRegistry }
        return registry
    }

    public func profile(id: String) -> ExpressionProfile {
        profiles.first { $0.id == id } ?? profiles.first { $0.id == "smith" }!
    }

    public enum ValidationError: Error { case invalidRegistry }
}
