import Foundation

/// Value snapshot used for a request and all of its tool continuations.
/// A new selection invalidates only the instructions, leaving message history intact.
public struct ConversationPromptSnapshot: Sendable {
    public let blocks: [SystemBlock]
    public let persona: CompanionPersona
    public let promptVersion: Int
    private let profileVersion: Int
    private let name: String
    private let spoken: Bool
    private let expressiveVoice: Bool
    /// The provider's conversation guidance: a change of provider rebuilds the instructions.
    private let guidance: [String]?

    public init(context: SmithContext, spoken: Bool) {
        blocks = context.stableBlocks(spoken: spoken)
        persona = context.persona
        promptVersion = PersonaPrompt.version
        profileVersion = context.persona.definition.version
        name = context.name
        self.spoken = spoken
        expressiveVoice = context.expressiveVoice
        guidance = context.guidance
    }

    public static func resolve(previous: Self?, context: SmithContext, spoken: Bool) -> Self {
        if let previous, previous.matches(context: context, spoken: spoken) { return previous }
        return Self(context: context, spoken: spoken)
    }

    public func matches(context: SmithContext, spoken: Bool) -> Bool {
        persona == context.persona && promptVersion == PersonaPrompt.version
            && profileVersion == context.persona.definition.version && name == context.name
            && self.spoken == spoken && expressiveVoice == context.expressiveVoice && guidance == context.guidance
    }
}
