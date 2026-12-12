import Foundation

/// What the companion has already asked about, across conversations, with what they answered:
/// so a new conversation doesn't ask the same things again, and builds on what they said. Holds
/// the pre-turn guidance's suggestions and the questions the companion actually asked, and the
/// open threads those questions touched (rested for a while). Kept two weeks.
public struct RaisedRecently: Codable, Sendable, Equatable {
    public struct Item: Codable, Sendable, Equatable {
        public var text: String
        public var raisedAt: Date
        public var conversationID: UUID
        /// Their reply to it, when the companion asked it and they answered.
        public var answer: String?
    }

    public var items: [Item]
    /// Open threads a question of the companion's touched, and when: left out of the opening
    /// memory for a while (they still come up when they mention them).
    public var threadsAsked: [UUID: Date]

    /// How long something counts as recently raised, the most kept, how long an asked-about thread
    /// rests, and the most of an answer kept.
    public static let keptFor: TimeInterval = 14 * 24 * 60 * 60
    public static let limit = 60
    public static let threadRest: TimeInterval = 7 * 24 * 60 * 60
    public static let answerLength = 300

    public init(items: [Item] = [], threadsAsked: [UUID: Date] = [:]) {
        self.items = items
        self.threadsAsked = threadsAsked
    }

    enum CodingKeys: String, CodingKey { case items, threadsAsked }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([Item].self, forKey: .items) ?? []
        threadsAsked = try container.decodeIfPresent([UUID: Date].self, forKey: .threadsAsked) ?? [:]
    }

    /// With these raised now in this conversation: one item per text (the newest), the old dropped.
    public func recording(_ texts: [String], conversationID: UUID, at now: Date) -> RaisedRecently {
        var kept = items.filter { item in now.timeIntervalSince(item.raisedAt) < Self.keptFor }
        for text in texts {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            kept.removeAll { item in item.text.caseInsensitiveCompare(trimmed) == .orderedSame }
            kept.append(Item(text: trimmed, raisedAt: now, conversationID: conversationID))
        }
        var updated = self
        updated.items = Array(kept.suffix(Self.limit))
        updated.threadsAsked = threadsAsked.filter { entry in now.timeIntervalSince(entry.value) < Self.threadRest }
        return updated
    }

    /// Their message, kept as the answer to the questions the companion just asked them.
    public func answering(_ questions: [String], with answer: String) -> RaisedRecently {
        let reply = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { return self }
        let clipped = reply.count > Self.answerLength ? String(reply.prefix(Self.answerLength)) + "…" : reply
        var updated = self
        for index in updated.items.indices where updated.items[index].answer == nil
            && questions.contains(where: { question in question.caseInsensitiveCompare(updated.items[index].text) == .orderedSame }) {
            updated.items[index].answer = clipped
        }
        return updated
    }

    /// These threads were just asked about.
    public func asking(aboutThreads threadIDs: [UUID], at now: Date) -> RaisedRecently {
        var updated = self
        for threadID in threadIDs { updated.threadsAsked[threadID] = now }
        return updated
    }

    /// Threads asked about lately, to leave out of the opening memory.
    public func restingThreads(now: Date) -> Set<UUID> {
        Set(threadsAsked.filter { entry in now.timeIntervalSince(entry.value) < Self.threadRest }.keys)
    }

    /// What earlier conversations raised in the last two weeks, newest first, with their answer
    /// where they gave one (this conversation's own threads may carry on, so they are left out).
    public func fromEarlierConversations(than conversationID: UUID, now: Date) -> [String] {
        earlier(than: conversationID, now: now).map { item in
            item.answer.map { answer in "\(item.text) (they said: \(answer))" } ?? item.text
        }
    }

    /// The questions earlier conversations asked and they answered, newest first.
    public func answeredInEarlierConversations(than conversationID: UUID, now: Date, limit: Int = 10) -> [Item] {
        Array(earlier(than: conversationID, now: now).filter { item in item.answer != nil }.prefix(limit))
    }

    func earlier(than conversationID: UUID, now: Date) -> [Item] {
        items.filter { item in item.conversationID != conversationID && now.timeIntervalSince(item.raisedAt) < Self.keptFor }.reversed()
    }

    /// The questions in a reply: each sentence that asks one.
    public static func questions(in reply: String) -> [String] {
        var found: [String] = []
        reply.enumerateSubstrings(in: reply.startIndex..., options: .bySentences) { sentence, _, _, _ in
            guard let sentence else { return }
            let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasSuffix("?") || trimmed.contains("?") { found.append(trimmed) }
        }
        return found
    }
}
