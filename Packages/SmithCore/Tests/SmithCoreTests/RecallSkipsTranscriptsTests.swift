import Testing
@testable import SmithCore

/// Recall never brings back whole chat transcripts or Apple Health's day records.
struct RecallSkipsTranscriptsTests {
    @Test func savedChatsAndAppleHealthDaysAreNeverRecalled() {
        let topics = [1: "Journal", 2: "Saved Chats", 3: "Apple Health"]
        let entries = [
            LiveEntry(id: 10, content: "<p>A walk by the river after work today.</p>",
                      metadata: ["_taxonomyId": 1], createdAt: "2026-12-17T10:00:00Z", updatedAt: "2026-12-17T10:00:00Z"),
            LiveEntry(id: 11, content: "<p>Them: hello there. Sam: good to see you.</p>",
                      metadata: ["_taxonomyId": 2, "_widgetType": "saved-chat"], createdAt: "2026-12-18T10:00:00Z", updatedAt: "2026-12-18T10:00:00Z"),
            LiveEntry(id: 12, content: "<p>Steps 8000, sleep seven hours, water six cups.</p>",
                      metadata: ["_taxonomyId": 3, "_widgetType": "apple-health-day"], createdAt: "2026-12-18T11:00:00Z", updatedAt: "2026-12-18T11:00:00Z"),
            LiveEntry(id: 13, content: "<p>A transcript filed in the topic without its kind.</p>",
                      metadata: ["_taxonomyId": 2], createdAt: "2026-12-18T12:00:00Z", updatedAt: "2026-12-18T12:00:00Z"),
        ]
        let recalled = RecallIndex.items(from: entries, topics: topics, neverMention: [])
        #expect(recalled.map(\.sourceID) == ["10"])
    }
}
