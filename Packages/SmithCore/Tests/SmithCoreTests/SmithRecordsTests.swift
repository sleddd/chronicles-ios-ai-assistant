import Foundation
import Testing
@testable import SmithCore

@Suite struct SmithRecordsTests {
    let now = Date(timeIntervalSince1970: 1_790_000_000)

    func fact(_ text: String, id: UUID = UUID()) -> SmithRecord {
        .fact(Fact(id: id, text: text, category: .people, source: .saidInChat, confirmed: true, at: now))
    }

    @Test func recordsRoundTripThroughAnEntry() throws {
        let records: [SmithRecord] = [
            fact("Maya is her sister"),
            .dontLearn(DontLearn(marker: "likes: coffee after", at: now)),
            .letter(Letter(date: now, yourMessage: "Rough day.", text: "My dear,\n\nI thought of you.\n\nHenry", favorite: true)),
            .conversation(ConversationSummary(day: "2026-11-25", text: "Talked about the new glasses.", at: now)),
        ]
        for record in records {
            let entry = record.entry(topicID: 42)
            #expect(entry.metadata["_taxonomyId"]?.int == 42)
            let back = try #require(SmithRecord.from(content: entry.content, metadata: entry.metadata, topic: record.topic, entryID: 9, updatedAt: now))
            #expect(back.id == record.id)
            #expect(back.fingerprint == record.fingerprint)
        }
    }

    @Test func entriesThePersonWroteAreReadByTopic() throws {
        let metadata: JSONValue = ["_taxonomyId": 7, "_customFields": [:]]
        let record = try #require(SmithRecord.from(content: "<p>Prefers mornings</p>", metadata: metadata, topic: SmithTopics.memories, entryID: 55, updatedAt: now))
        guard case .fact(let parsedFact) = record else { Issue.record("not a fact"); return }
        #expect(parsedFact.text == "Prefers mornings")
        #expect(record.id == UUID.fromEntry(55))   // stable across syncs
        #expect(SmithTopics.which("  smith MEMORIES ") == SmithTopics.memories)
        #expect(ExportParser.kind(of: "Letters") == "smith")   // never read as journal
    }

    @Test func mergeFollowsWhereTheChangeHappened() {
        let recordA = fact("A"), recordB = fact("B")
        let recordAEdited: SmithRecord = { if case .fact(var editedFact) = recordA { editedFact.text = "A2"; return .fact(editedFact) }; return recordA }()
        let base = [recordA.id: recordA.fingerprint, recordB.id: recordB.fingerprint]

        // Edited here → update Chronicles
        var mergePlan = SmithMerge.plan(remote: [.init(entryID: 1, record: recordA, owned: true)], local: [recordAEdited], base: [recordA.id: recordA.fingerprint])
        #expect(mergePlan.update.map(\.entryID) == [1] && mergePlan.keep == [recordAEdited])

        // Edited in Chronicles → take it
        mergePlan = SmithMerge.plan(remote: [.init(entryID: 1, record: recordAEdited, owned: true)], local: [recordA], base: [recordA.id: recordA.fingerprint])
        #expect(mergePlan.update.isEmpty && mergePlan.keep == [recordAEdited])

        // Deleted here → delete the entry; deleted elsewhere → gone here
        mergePlan = SmithMerge.plan(remote: [.init(entryID: 1, record: recordA, owned: true), .init(entryID: 2, record: recordB, owned: true)], local: [recordB], base: base)
        #expect(mergePlan.delete == [1] && mergePlan.keep == [recordB])
        mergePlan = SmithMerge.plan(remote: [.init(entryID: 2, record: recordB, owned: true)], local: [recordA, recordB], base: base)
        #expect(mergePlan.keep == [recordB] && mergePlan.create.isEmpty)

        // New here → create; new elsewhere → add here
        let recordC = fact("C")
        mergePlan = SmithMerge.plan(remote: [.init(entryID: 2, record: recordB, owned: true)], local: [recordB, recordC], base: [recordB.id: recordB.fingerprint])
        #expect(mergePlan.create == [recordC] && mergePlan.keep == [recordB, recordC])
        mergePlan = SmithMerge.plan(remote: [.init(entryID: 3, record: recordC, owned: true)], local: [], base: [:])
        #expect(mergePlan.keep == [recordC] && mergePlan.create.isEmpty)

        // Both changed → Chronicles wins. The person's own entries follow the same rules:
        // what they edit or delete in Smith is sent, not put back
        let recordAOther: SmithRecord = { if case .fact(var editedFact) = recordA { editedFact.text = "A3"; return .fact(editedFact) }; return recordA }()
        mergePlan = SmithMerge.plan(remote: [.init(entryID: 1, record: recordAOther, owned: true)], local: [recordAEdited], base: [recordA.id: recordA.fingerprint])
        #expect(mergePlan.keep == [recordAOther] && mergePlan.update.isEmpty)
        mergePlan = SmithMerge.plan(remote: [.init(entryID: 4, record: recordA, owned: false)], local: [recordAEdited], base: [recordA.id: recordA.fingerprint])
        #expect(mergePlan.keep == [recordAEdited] && mergePlan.update.map(\.entryID) == [4])
        mergePlan = SmithMerge.plan(remote: [.init(entryID: 4, record: recordA, owned: false)], local: [], base: [recordA.id: recordA.fingerprint])
        #expect(mergePlan.delete == [4] && mergePlan.keep.isEmpty)
        // Never agreed on (first sight of it): Chronicles' copy is taken, nothing is sent
        mergePlan = SmithMerge.plan(remote: [.init(entryID: 4, record: recordA, owned: false)], local: [recordAEdited], base: [:])
        #expect(mergePlan.keep == [recordA] && mergePlan.update.isEmpty && mergePlan.delete.isEmpty)
        // The topic of Smith's own is "Smith letters"; a plain "Letters" topic is the person's
        #expect(SmithTopics.which("Letters") == nil && SmithTopics.which("smith letters") == SmithTopics.letters)
    }
}

@Suite struct WellnessTests {
    @Test func theCardsNumbersAreReadButNeverItsNotes() throws {
        var root = try JSONSerialization.jsonObject(with: Fixture.exportData) as! [String: Any]
        var entries = root["entries"] as! [[String: Any]]
        for entryIndex in entries.indices where "\(entries[entryIndex]["id"]!)" == "901" {
            entries[entryIndex]["metadata"] = ["_widgetType": "wellness-checkin",
                                      "_customFields": ["date": Fixture.today, "moodScore": 4, "sleepHours": 7.5, "waterGlasses": 3,
                                                        "stress": 2, "eating": "just_right", "notes": "CANARY-WELLNESS-6RR"]]
        }
        root["entries"] = entries
        let parsed = try ExportParser.parse(try JSONSerialization.data(withJSONObject: root), now: Fixture.now)
        let wellness = try #require(parsed.snapshot.wellness.first { $0.date == Fixture.today })
        #expect(wellness.entryID == "901" && wellness.mood == 4 && wellness.water == 3)
        #expect(wellness.line.contains("mood Good") && wellness.line.contains("slept 7.5h") && wellness.line.contains("water 3 of 8") && wellness.line.contains("stress Low"))
        let saved = String(data: try JSONEncoder().encode(parsed.snapshot), encoding: .utf8)!
        #expect(!saved.contains("CANARY-WELLNESS-6RR"))
        #expect(!parsed.journal.contains { $0.text.contains("CANARY-WELLNESS-6RR") })
    }
}
