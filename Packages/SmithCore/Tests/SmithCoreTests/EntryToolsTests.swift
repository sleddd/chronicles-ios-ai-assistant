import Foundation
import Testing
@testable import SmithCore

/// Create, read, update and delete over any entry shared with AI; nothing kept from AI is touched.
@Suite struct EntryToolsTests {
    let now = ISO8601DateFormatter().date(from: "2026-11-25T14:00:00Z")!

    func tools(_ server: FakeChronicles, writes: Collector = Collector()) async throws -> [LocalTool] {
        let client = ChroniclesClient(transport: server)
        guard case .unlocked(let session) = try await client.signIn(email: FakeChronicles.email, password: FakeChronicles.password) else {
            Issue.record("expected unlock"); throw ChroniclesError.locked
        }
        let sync = ChroniclesLiveSync(client: client, session: session)
        _ = try await sync.refresh(now: now)
        let writer = ChroniclesWriter(client: client, session: session)
        var actionContext = ChroniclesActionContext(
            writer: { writer }, snapshot: { nil }, topicID: { await sync.topicID(named: $0) }, hiddenTopicIDs: { [6] },
            estimateNutrients: { _, _, _ in nil }, didWrite: { writes.add($0.summary) }, now: { self.now },
            timeZone: TimeZone(identifier: "UTC")!)
        actionContext.visibleEntries = { await sync.visibleEntries() }
        actionContext.topicNames = { await sync.topicNameList() }
        return EntryTools.all(actionContext) + [WellnessHistoryTool(actionContext)]
    }

    func run(_ tools: [LocalTool], _ name: String, _ input: JSONValue = [:]) async throws -> String {
        try await tools.first { $0.name == name }!.run(input)
    }

    func server() throws -> FakeChronicles {
        let fakeServer = try seededServer()
        try fakeServer.put(entry: 60, content: "<p>Secret idea CANARY-AIHIDDEN</p>", metadata: ["_taxonomyId": 7, "_aiHidden": true])
        try fakeServer.put(entry: 70, content: "<p>Paint the shed blue</p>", metadata: ["_taxonomyId": 7, "_customFields": ["mood": "keen"]])
        return fakeServer
    }

    @Test func listsAndFindsOnlyWhatIsShared() async throws {
        let entryTools = try await tools(server())
        let topics = try await run(entryTools, "list_topics")
        #expect(topics.contains("- Idea: 1 entries; fields: mood"))
        #expect(!topics.contains("Therapy notes"))
        let found = try await run(entryTools, "find_entries", ["topic": "Idea"])
        #expect(found.contains("#70 [Idea]") && found.contains("\"mood\":\"keen\""))
        #expect(!found.contains("CANARY"))
        let all = try await run(entryTools, "find_entries", ["limit": 50])
        #expect(!all.contains("CANARY-LIVE-THERAPY") && !all.contains("CANARY-AIHIDDEN"))
        #expect(try await run(entryTools, "find_entries", ["query": "landlord"]).contains("#20 [Journal]"))
        #expect(try await run(entryTools, "find_entries", ["topic": "Therapy notes"]).contains("kept from AI"))
    }

    @Test func readsWholeButNeverWhatIsKeptFromAI() async throws {
        let entryTools = try await tools(server())
        let read = try await run(entryTools, "read_entry", ["id": 70])
        #expect(read.contains("Paint the shed blue") && read.contains("mood"))
        for id in [30, 60] {
            let reply = try await run(entryTools, "read_entry", ["id": .number(Double(id))])
            #expect(reply.contains("kept from AI") && !reply.contains("CANARY"))
        }
    }

    @Test func createsUpdatesAndDeletesWithConsent() async throws {
        let fakeServer = try server()
        let writes = Collector()
        let entryTools = try await tools(fakeServer, writes: writes)

        // Without consent nothing changes
        #expect(try await run(entryTools, "create_entry", ["topic": "Idea", "text": "x", "explicit": false]).hasPrefix("Not done."))
        #expect(try await run(entryTools, "update_entry", ["id": 70, "text": "x", "explicit": false]).hasPrefix("Not done."))
        #expect(try await run(entryTools, "delete_entry", ["id": 70, "explicit": false]).hasPrefix("Not done."))
        #expect(fakeServer.created.isEmpty && fakeServer.decrypt(70) != nil)

        let made = try await run(entryTools, "create_entry", ["topic": "Idea", "text": "Build a bird box", "fields": ["mood": "curious"], "explicit": true])
        #expect(made.hasPrefix("Created entry #"))
        let id = try #require(fakeServer.created.first)
        let (content, metadata) = try #require(fakeServer.decrypt(id))
        #expect(content.contains("Build a bird box") && metadata["_taxonomyId"]?.int == 7 && metadata["_customFields"]?["mood"]?.string == "curious")

        let updated = try await run(entryTools, "update_entry", ["id": 70, "text": "Paint the shed green", "fields": ["mood": .null, "colour": "green"], "topic": "Journal", "explicit": true])
        #expect(updated.hasPrefix("Updated entry #70"))
        let (updatedContent, updatedMetadata) = try #require(fakeServer.decrypt(70))
        #expect(updatedContent.contains("green") && updatedMetadata["_taxonomyId"]?.int == 2)
        #expect(updatedMetadata["_customFields"]?["mood"] == nil && updatedMetadata["_customFields"]?["colour"]?.string == "green")

        #expect(try await run(entryTools, "delete_entry", ["id": 70, "explicit": true]).hasPrefix("Deleted entry #70"))
        #expect(fakeServer.decrypt(70) == nil)
        #expect(writes.items.count == 3)
    }

    @Test func neverWritesWhatIsKeptFromAI() async throws {
        let fakeServer = try server()
        let entryTools = try await tools(fakeServer)
        #expect(try await run(entryTools, "create_entry", ["topic": "Therapy notes", "text": "x", "explicit": true]).contains("kept from AI"))
        #expect(try await run(entryTools, "update_entry", ["id": 60, "text": "x", "explicit": true]).contains("kept from AI"))
        #expect(try await run(entryTools, "delete_entry", ["id": 60, "explicit": true]).contains("kept from AI"))
        #expect(try await run(entryTools, "update_entry", ["id": 70, "topic": "Therapy notes", "explicit": true]).contains("kept from AI"))
        #expect(fakeServer.created.isEmpty && fakeServer.decrypt(60) != nil && fakeServer.decrypt(70)?.1["_taxonomyId"]?.int == 7)
    }

    @Test func wellnessHistoryReadsTheCheckInsOfASpan() async throws {
        let fakeServer = try server()
        try fakeServer.put(entry: 80, content: "", metadata: ["_widgetType": "wellness-checkin", "_customFields": [
            "date": "2026-11-24", "sleepHours": 4, "sleepQuality": 2, "moodScore": 3, "waterGlasses": 0, "notes": "CANARY-WELLNESS-NOTE"]])
        try fakeServer.put(entry: 81, content: "", metadata: ["_widgetType": "wellness-checkin", "_customFields": ["date": "2026-11-01", "sleepHours": 9]])
        let entryTools = try await tools(fakeServer)
        let week = try await run(entryTools, "wellness_history")
        #expect(week == "2026-11-24: slept 4h (rested 2/5), mood 3/5")
        #expect(try await run(entryTools, "wellness_history", ["from": "2026-11-01", "to": "2026-11-02"]) == "2026-11-01: slept 9h")
        #expect(try await run(entryTools, "wellness_history", ["from": "2026-10-01", "to": "2026-10-02"]).hasPrefix("No wellness check-ins"))
    }
}
