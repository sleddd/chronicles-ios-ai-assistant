import Foundation
import Testing
@testable import SmithCore

/// Saving what they sent, word for word: the app copies their message itself, so a long paste
/// (a whole chat from another app) is never cut down to the paragraph the model chose to retype.
@Suite struct SaveMessageTests {
    let now = ISO8601DateFormatter().date(from: "2026-11-25T14:00:00Z")!
    let timeZone = TimeZone(identifier: "UTC")!

    func tool(_ server: FakeChronicles, sent: [String], writes: Collector = Collector()) async throws -> SaveMessageTool {
        let client = ChroniclesClient(transport: server)
        guard case .unlocked(let session) = try await client.signIn(email: FakeChronicles.email, password: FakeChronicles.password) else {
            Issue.record("expected unlock"); throw ChroniclesError.locked
        }
        let sync = ChroniclesLiveSync(client: client, session: session)
        let snapshot = try await sync.refresh(now: now).snapshot
        let writer = ChroniclesWriter(client: client, session: session)
        let actionContext = ChroniclesActionContext(
            writer: { writer }, snapshot: { snapshot }, topicID: { await sync.topicID(named: $0) }, hiddenTopicIDs: { [6] },
            estimateNutrients: { _, _, _ in nil }, didWrite: { writes.add($0.summary) }, now: { self.now }, timeZone: timeZone)
        return SaveMessageTool(actionContext) { sent }
    }

    /// A pasted chat: many paragraphs, longer than any note the model would write out
    let pasted = (1...300).map { "Paragraph \($0): we talked about the move, the boxes and the plan for Tuesday." }.joined(separator: "\n")

    @Test func aLongPasteIsSavedWholeWithNothingRetyped() async throws {
        let server = try seededServer()
        let reply = try await tool(server, sent: [pasted, "save that whole conversation to my journal"]).run([:])
        #expect(reply.contains("word for word to Journal"))
        let id = try #require(server.created.first)
        let saved = try #require(server.decrypt(id)?.0)
        // Every paragraph is there, the first and the last
        #expect(saved.contains("Paragraph 1:") && saved.contains("Paragraph 300:"))
        #expect(saved.components(separatedBy: "<p>").count - 1 == 300)
    }

    @Test func itPicksTheMessageByItsFirstWordsAndTakesATitleAndTopic() async throws {
        let server = try seededServer()
        let reply = try await tool(server, sent: ["An idea: paint the shed blue, then the fence", pasted, "keep the idea one"])
            .run(["starts_with": "an idea", "topic": "Idea", "title": "Shed"])
        #expect(reply.contains("to Idea"))
        let id = try #require(server.created.first)
        let saved = try #require(server.decrypt(id)?.0)
        #expect(saved.hasPrefix("<p>Shed</p><p>An idea: paint the shed blue"))
        #expect(!saved.contains("Paragraph"))
    }

    @Test func pastWhatOneEntryCarriesItIsSavedInParts() async throws {
        let parts = SaveMessageTool.parts(String(repeating: "line of text\n", count: 100), size: 300)
        #expect(parts.count > 1)
        #expect(parts.allSatisfy { $0.count <= 300 })
        // Nothing lost: the pieces put back together are the text, line for line
        #expect(parts.joined(separator: "\n").split(separator: "\n").count == 100)
    }

    @Test func withNothingNamedTheMostRecentLongMessageIsTheOne() {
        #expect(SaveMessageTool.pick(["short", pasted, "save it"], startsWith: nil) == pasted)
        // No long message: the one before this request
        #expect(SaveMessageTool.pick(["remember the shed is blue", "save that"], startsWith: nil) == "remember the shed is blue")
        #expect(SaveMessageTool.pick(["one", "two"], startsWith: "three") == nil)
    }

    @Test func notIntoATopicKeptFromAI() async throws {
        let server = try seededServer()
        let reply = try await tool(server, sent: [pasted, "save it"]).run(["topic": "Therapy notes"])
        #expect(reply.contains("keep Therapy notes from AI"))
        #expect(server.created.isEmpty)
    }

    @Test func savingSitsInTheJournalNamespace() {
        #expect(Set(ToolGroups.groups.first { $0.name == "journal" }!.tools).isSuperset(of: ["save_note", "save_message", "save_conversation"]))
    }
}
