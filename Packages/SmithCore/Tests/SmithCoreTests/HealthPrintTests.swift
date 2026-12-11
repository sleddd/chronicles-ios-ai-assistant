import Testing
import Foundation
@testable import SmithCore

@Suite struct HealthPrintTests {
    @Test func medicationsPage() {
        let entry = LiveEntry(id: 1, content: "<p>Magnesium</p>", metadata: ["_taxonomyId": 4, "_customFields": ["medicationName": "Magnesium <b>", "dosage": "200 mg",
                              "frequency": "once_daily", "isActive": false, "notes": "With food"]], createdAt: "2026-12-01T09:00:00.000Z", updatedAt: "")
        let html = HealthPrint.medications([entry], topics: [4: "Medication"], printedOn: Date(timeIntervalSince1970: 1_796_000_000))
        #expect(html.contains("<h1>Medications</h1>"))
        #expect(html.contains("Printed "))
        #expect(html.contains("<td>Magnesium &lt;b&gt;</td><td>200 mg</td><td>Once daily</td><td>No</td><td>With food</td>"))
    }

    @Test func emptyTableSaysSo() {
        #expect(HealthPrint.allergies([], topics: [:]).contains("No entries."))
    }
}
