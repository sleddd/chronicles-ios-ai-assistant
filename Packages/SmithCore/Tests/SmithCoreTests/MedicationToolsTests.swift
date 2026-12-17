import Foundation
import Testing
@testable import SmithCore

/// Sam adds and changes medications as Chronicles keeps them, with each change dated.
@Suite struct MedicationToolsTests {
    let now = ISO8601DateFormatter().date(from: "2026-11-25T14:00:00Z")!

    func tools(_ server: FakeChronicles, hidden: Set<Int> = [6]) async throws -> [LocalTool] {
        let client = ChroniclesClient(transport: server)
        guard case .unlocked(let session) = try await client.signIn(email: FakeChronicles.email, password: FakeChronicles.password) else {
            Issue.record("expected unlock"); throw ChroniclesError.locked
        }
        let sync = ChroniclesLiveSync(client: client, session: session)
        _ = try await sync.refresh(now: now)
        let writer = ChroniclesWriter(client: client, session: session)
        var snapshot = ChroniclesSnapshot(exportedAt: now)
        snapshot.medications = [Medication(id: "40", name: "Vitamin D", dosage: "1000 IU", frequency: "once_daily", scheduleTimes: ["08:00"], isActive: true)]
        let held = snapshot
        var actionContext = ChroniclesActionContext(
            writer: { writer }, snapshot: { held }, topicID: { await sync.topicID(named: $0) }, hiddenTopicIDs: { hidden },
            estimateNutrients: { _, _, _ in nil }, didWrite: { _ in }, now: { self.now }, timeZone: TimeZone(identifier: "UTC")!)
        actionContext.visibleEntries = { await sync.visibleEntries() }
        actionContext.topicNames = { await sync.topicNameList() }
        return [AddMedicationTool(actionContext), UpdateMedicationTool(actionContext)]
    }

    func run(_ tools: [LocalTool], _ name: String, _ input: JSONValue) async throws -> String {
        try await tools.first { $0.name == name }!.run(input)
    }

    @Test func addsAMedicationRecordedAsStarted() async throws {
        let server = try seededServer()
        let medicationTools = try await tools(server)
        #expect(try await run(medicationTools, "add_medication", ["name": "Melatonin ER", "explicit": false]).hasPrefix("Not done."))
        let added = try await run(medicationTools, "add_medication", ["name": "Melatonin ER", "dosage": "3 mg", "frequency": "once_daily",
                                                                      "schedule_times": ["21:30"], "explicit": true])
        #expect(added.hasPrefix("Added Melatonin ER to the med list (21:30)"))
        let id = try #require(server.created.first)
        let (content, metadata) = try #require(server.decrypt(id))
        let fields = metadata["_customFields"]
        #expect(content.contains("Melatonin ER") && metadata["_taxonomyId"]?.int == 4)
        #expect(fields?["medicationName"]?.string == "Melatonin ER" && fields?["dosage"]?.string == "3 mg")
        #expect(fields?["scheduleTimes"] == ["21:30"] && fields?["isActive"]?.bool == true)
        #expect(fields?["_changes"] == [["date": "2026-11-25", "kind": "started", "to": "3 mg"]])
        // Twice daily with no times named: Chronicles' usual times
        _ = try await run(medicationTools, "add_medication", ["name": "DAO", "frequency": "twice_daily", "explicit": true])
        let dao = try #require(server.created.last.flatMap { server.decrypt($0) })
        #expect(dao.1["_customFields"]?["scheduleTimes"] == ["08:00", "20:00"])
        // One already there
        #expect(try await run(medicationTools, "add_medication", ["name": "vitamin d", "explicit": true]).contains("already in their med list"))
    }

    @Test func refusedWhenMedicationIsKeptFromAI() async throws {
        let server = try seededServer()
        let medicationTools = try await tools(server, hidden: [4, 6])
        #expect(try await run(medicationTools, "add_medication", ["name": "Melatonin", "explicit": true]).contains("kept from AI"))
        #expect(server.created.isEmpty)
    }

    @Test func changesAreDatedAsChroniclesDatesThem() async throws {
        let server = try seededServer()
        let medicationTools = try await tools(server)
        let updated = try await run(medicationTools, "update_medication", ["medication": "vitamin d", "dosage": "2000 IU", "explicit": true])
        #expect(updated == "Updated Vitamin D (dosage).")
        var fields = try #require(server.decrypt(40)).1["_customFields"]
        #expect(fields?["dosage"]?.string == "2000 IU")
        #expect(fields?["_changes"] == [["date": "2026-11-25", "kind": "dose", "from": "1000 IU", "to": "2000 IU"]])
        _ = try await run(medicationTools, "update_medication", ["medication": "vitamin d", "active": false, "explicit": true])
        fields = try #require(server.decrypt(40)).1["_customFields"]
        #expect(fields?["isActive"]?.bool == false)
        #expect(fields?["_changes"]?.array?.last == ["date": "2026-11-25", "kind": "stopped"])
    }

    @Test func aChangeUndoneTheSameDayDisappears() {
        let before: [String: JSONValue] = ["dosage": "1 mg", "frequency": "once_daily", "scheduleTimes": ["08:00"], "isActive": true,
                                           "_changes": [["date": "2026-11-25", "kind": "dose", "from": "1 mg", "to": "2 mg"]]]
        var after = before
        after["dosage"] = "1 mg"
        let recorded = MedicationChanges.withChanges(before: ["dosage": "2 mg", "frequency": "once_daily", "scheduleTimes": ["08:00"], "isActive": true,
                                                              "_changes": before["_changes"]!], after: after, today: "2026-11-25")
        #expect(recorded["_changes"] == [])
    }
}
