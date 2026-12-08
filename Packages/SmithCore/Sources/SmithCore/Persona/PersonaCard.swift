import Foundation

/// Display metadata and expression direction for one persistent Smith identity.
public struct PersonaCard: Sendable {
    public struct Aspect: Identifiable, Sendable {
        public let name: String
        public let detail: String
        public var id: String { name + detail }
        public init(_ name: String, _ detail: String) { self.name = name; self.detail = detail }
    }
    public let archetype: String
    public let corePersonality: [Aspect]
    public let conversationalStyle: [Aspect]
    public let acousticVoice: [Aspect]
    public let prompt: String
    public let spokenDirection: String?
    public var fullPrompt: String {
        guard let spokenDirection else { return prompt }
        return prompt + "\n\n" + spokenDirection
    }
}

extension CompanionPersona {
    public var card: PersonaCard {
        PersonaCard(
            archetype: definition.expressiveProfile,
            corePersonality: [
                .init("Identity", "The same Smith companion across every expression profile"),
                .init("Character", "Intelligent, perceptive, inquisitive, imaginative, pragmatic and independently minded"),
                .init("Continuity", "Shared memories, interests, opinions and relationship across all profiles"),
            ],
            conversationalStyle: definition.toneAndStyle.map { .init("", $0) },
            acousticVoice: [.init("Delivery", definition.voiceDirection)],
            prompt: prompt,
            spokenDirection: spokenDirection)
    }
}
