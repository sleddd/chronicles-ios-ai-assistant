import Foundation

/// The conversation under way, as it is kept sealed on the device after each reply: if the app
/// quits or is restarted before the conversation is summed up, it is summed up at the next
/// unlock, so the next conversation can carry on from it.
public struct ConversationUnderWay: Codable, Sendable {
    public var began: Date
    /// What was said (no system notes).
    public var messages: [JSONValue]
    /// The summary it already has, if it was summed up part-way (brought up to date, not added again).
    public var summaryID: UUID?
    /// The memories formed in it.
    public var notes: [UUID]
    /// What was said, word for word ("Me: …", one turn after another), to save to Saved Chats when it closes.
    public var transcript: String?
    /// Its entry in Saved Chats, once saved (brought up to date, not saved again).
    public var savedChatEntryID: Int?

    public init(began: Date, messages: [JSONValue], summaryID: UUID?, notes: [UUID], transcript: String? = nil, savedChatEntryID: Int? = nil) {
        self.began = began; self.messages = messages; self.summaryID = summaryID; self.notes = notes
        self.transcript = transcript; self.savedChatEntryID = savedChatEntryID
    }
}
