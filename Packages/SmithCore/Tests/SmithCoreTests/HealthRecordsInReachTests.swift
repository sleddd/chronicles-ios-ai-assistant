import Testing
import Foundation
@testable import SmithCore

/// Their allergies, conditions and medications are in front of Sam every reply, and any topic
/// (forms included) can be searched.
@Suite struct HealthRecordsInReachTests {
    let topics = [4: "Medication", 5: "Allergy", 7: "Conditions"]

    func entry(_ id: Int, _ topic: Int, _ fields: JSONValue, content: String = "") -> LiveEntry {
        LiveEntry(id: id, content: content, metadata: ["_taxonomyId": .number(Double(topic)), "_customFields": fields],
                  createdAt: "2026-12-10T09:00:00.000Z", updatedAt: "2026-12-10T09:00:00.000Z")
    }

    @Test func everyReplyHasTheirAllergiesConditionsAndMedications() {
        let entries = [
            entry(1, 5, ["allergen": "Peanuts", "severity": 8, "reaction": "Hives"]),
            entry(2, 7, ["conditionName": "Asthma"]),
            entry(3, 4, ["medicationName": "Montelukast", "dosage": "10 mg", "frequency": "once_daily"]),
        ]
        let health = HealthDataTool.recent([], entries: entries, topics: topics)
        #expect(health?.contains("Allergies") == true && health?.contains("Peanuts (8/10; Hives)") == true)
        #expect(health?.contains("Asthma") == true && health?.contains("Montelukast") == true)
        // Nothing at all: nothing said
        #expect(HealthDataTool.recent([], entries: [], topics: topics) == nil)
    }

    @Test func aFormTopicReadsByItsFields() {
        let lines = JournalSearch.fieldLines(["allergen": "Shellfish", "severity": 9, "reaction": "", "tags": ["x"], "_internal": "y", "onHand": true])
        #expect(lines == ["allergen: Shellfish", "onHand: yes", "severity: 9"])
        #expect(JournalSearch.matches(JournalQuery(words: ["shellfish"], topic: "allergy"), day: "2026-12-10", topic: "Allergy", tags: [],
                                      text: lines.joined(separator: "\n")))
    }
}
