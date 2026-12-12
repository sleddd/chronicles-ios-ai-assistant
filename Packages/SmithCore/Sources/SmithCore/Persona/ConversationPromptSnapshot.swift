import Foundation

/// The system prompt for a conversation, kept for each request and its tool continuations so
/// it stays the same from turn to turn. A change to what it is built from (the companion's name,
/// their name, memory on or off, how replies are read aloud, the linguistic voice, the formed companion
/// and how it has developed) rebuilds only the instructions,
/// leaving message history intact.
public struct ConversationPromptSnapshot: Sendable {
    public let blocks: [SystemBlock]
    private let name: String
    private let spoken: Bool
    private let expressiveVoice: Bool
    /// Whether AI Memory is on: its foundation is a section of the instructions.
    private let memoryEnabled: Bool
    /// The name they gave Chronicles, as the identity section names them.
    private let userName: String?
    /// The linguistic voice the instructions were built with.
    private let linguisticProfileID: String?
    /// The formed companion the instructions were built with (reflection can change it).
    private let companionIdentity: CompanionIdentity?

    public init(context: SmithContext, spoken: Bool) {
        blocks = context.stableBlocks(spoken: spoken)
        name = context.name
        self.spoken = spoken
        expressiveVoice = context.expressiveVoice
        memoryEnabled = context.memoryEnabled
        userName = SmithContext.userName(context.snapshot)
        linguisticProfileID = context.linguisticProfileID
        companionIdentity = context.companionIdentity
    }

    public static func resolve(previous: Self?, context: SmithContext, spoken: Bool) -> Self {
        if let previous, previous.matches(context: context, spoken: spoken) { return previous }
        return Self(context: context, spoken: spoken)
    }

    public func matches(context: SmithContext, spoken: Bool) -> Bool {
        name == context.name && self.spoken == spoken && expressiveVoice == context.expressiveVoice
            && memoryEnabled == context.memoryEnabled && userName == SmithContext.userName(context.snapshot)
            && linguisticProfileID == context.linguisticProfileID && companionIdentity == context.companionIdentity
    }
}
