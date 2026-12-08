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
        var ctx = ChroniclesActionContext(
            writer: { writer }, snapshot: { nil }, topicID: { await sync.topicID(named: $0) }, hiddenTopicIDs: { [6] },
            estimateNutrients: { _, _, _ in nil }, didWrite: { writes.add($0.summary) }, now: { self.now },
            timeZone: TimeZone(identifier: "UTC")!)
        ctx.visibleEntries = { await sync.visibleEntries() }
        ctx.topicNames = { await sync.topicNameList() }
        return EntryTools.all(ctx) + [WellnessHistoryTool(ctx)]
    }

    func run(_ tools: [LocalTool], _ name: String, _ input: JSONValue = [:]) async throws -> String {
        try await tools.first { $0.name == name }!.run(input)
    }

    func server() throws -> FakeChronicles {
        let s = try seededServer()
        try s.put(entry: 60, content: "<p>Secret idea CANARY-AIHIDDEN</p>", metadata: ["_taxonomyId": 7, "_aiHidden": true])
        try s.put(entry: 70, content: "<p>Paint the shed blue</p>", metadata: ["_taxonomyId": 7, "_customFields": ["mood": "keen"]])
        return s
    }

    @Test func listsAndFindsOnlyWhatIsShared() async throws {
        let t = try await tools(server())
        let topics = try await run(t, "list_topics")
        #expect(topics.contains("- Idea: 1 entries; fields: mood"))
        #expect(!topics.contains("Therapy notes"))
        let found = try await run(t, "find_entries", ["topic": "Idea"])
        #expect(found.contains("#70 [Idea]") && found.contains("\"mood\":\"keen\""))
        #expect(!found.contains("CANARY"))
        let all = try await run(t, "find_entries", ["limit": 50])
        #expect(!all.contains("CANARY-LIVE-THERAPY") && !all.contains("CANARY-AIHIDDEN"))
        #expect(try await run(t, "find_entries", ["query": "landlord"]).contains("#20 [Journal]"))
        #expect(try await run(t, "find_entries", ["topic": "Therapy notes"]).contains("kept from AI"))
    }

    @Test func readsWholeButNeverWhatIsKeptFromAI() async throws {
        let t = try await tools(server())
        let read = try await run(t, "read_entry", ["id": 70])
        #expect(read.contains("Paint the shed blue") && read.contains("mood"))
        for id in [30, 60] {
            let out = try await run(t, "read_entry", ["id": .number(Double(id))])
            #expect(out.contains("kept from AI") && !out.contains("CANARY"))
        }
    }

    @Test func createsUpdatesAndDeletesWithConsent() async throws {
        let s = try server()
        let writes = Collector()
        let t = try await tools(s, writes: writes)

        // Without consent nothing changes
        #expect(try await run(t, "create_entry", ["topic": "Idea", "text": "x", "explicit": false]).hasPrefix("Not done."))
        #expect(try await run(t, "update_entry", ["id": 70, "text": "x", "explicit": false]).hasPrefix("Not done."))
        #expect(try await run(t, "delete_entry", ["id": 70, "explicit": false]).hasPrefix("Not done."))
        #expect(s.created.isEmpty && s.decrypt(70) != nil)

        let made = try await run(t, "create_entry", ["topic": "Idea", "text": "Build a bird box", "fields": ["mood": "curious"], "explicit": true])
        #expect(made.hasPrefix("Created entry #"))
        let id = try #require(s.created.first)
        let (content, meta) = try #require(s.decrypt(id))
        #expect(content.contains("Build a bird box") && meta["_taxonomyId"]?.int == 7 && meta["_customFields"]?["mood"]?.string == "curious")

        let updated = try await run(t, "update_entry", ["id": 70, "text": "Paint the shed green", "fields": ["mood": .null, "colour": "green"], "topic": "Journal", "explicit": true])
        #expect(updated.hasPrefix("Updated entry #70"))
        let (c2, m2) = try #require(s.decrypt(70))
        #expect(c2.contains("green") && m2["_taxonomyId"]?.int == 2)
        #expect(m2["_customFields"]?["mood"] == nil && m2["_customFields"]?["colour"]?.string == "green")

        #expect(try await run(t, "delete_entry", ["id": 70, "explicit": true]).hasPrefix("Deleted entry #70"))
        #expect(s.decrypt(70) == nil)
        #expect(writes.items.count == 3)
    }

    @Test func neverWritesWhatIsKeptFromAI() async throws {
        let s = try server()
        let t = try await tools(s)
        #expect(try await run(t, "create_entry", ["topic": "Therapy notes", "text": "x", "explicit": true]).contains("kept from AI"))
        #expect(try await run(t, "update_entry", ["id": 60, "text": "x", "explicit": true]).contains("kept from AI"))
        #expect(try await run(t, "delete_entry", ["id": 60, "explicit": true]).contains("kept from AI"))
        #expect(try await run(t, "update_entry", ["id": 70, "topic": "Therapy notes", "explicit": true]).contains("kept from AI"))
        #expect(s.created.isEmpty && s.decrypt(60) != nil && s.decrypt(70)?.1["_taxonomyId"]?.int == 7)
    }

    @Test func wellnessHistoryReadsTheCheckInsOfASpan() async throws {
        let s = try server()
        try s.put(entry: 80, content: "", metadata: ["_widgetType": "wellness-checkin", "_customFields": [
            "date": "2026-11-24", "sleepHours": 4, "sleepQuality": 2, "moodScore": 3, "waterGlasses": 0, "notes": "CANARY-WELLNESS-NOTE"]])
        try s.put(entry: 81, content: "", metadata: ["_widgetType": "wellness-checkin", "_customFields": ["date": "2026-11-01", "sleepHours": 9]])
        let t = try await tools(s)
        let week = try await run(t, "wellness_history")
        #expect(week == "2026-11-24: slept 4h (rested 2/5), mood 3/5")
        #expect(try await run(t, "wellness_history", ["from": "2026-11-01", "to": "2026-11-02"]) == "2026-11-01: slept 9h")
        #expect(try await run(t, "wellness_history", ["from": "2026-10-01", "to": "2026-10-02"]).hasPrefix("No wellness check-ins"))
    }
}
