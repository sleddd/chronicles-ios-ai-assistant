import Foundation
import Testing
@testable import SmithCore

/// The guidance step is given what is recent: the last few conversations and the last few days of entries.
struct RecentForGuidanceTests {
    let today = "2026-12-18"

    @Test func theLatestConversationsComeNewestFirstWithWhenTheyWere() throws {
        let summaries = [
            ConversationSummary(day: "2026-12-10", text: "They talked about the old trip."),
            ConversationSummary(day: "2026-12-17", text: "They planned the weekend."),
            ConversationSummary(day: "2026-12-16", text: "They talked through the new job."),
            ConversationSummary(day: "2026-12-15", text: "They talked about the garden."),
        ]
        let text = try #require(RecentForGuidance.conversations(summaries, today: today))
        let weekend = try #require(text.range(of: "They planned the weekend."))
        let job = try #require(text.range(of: "They talked through the new job."))
        #expect(weekend.lowerBound < job.lowerBound)
        #expect(text.contains("- yesterday, Thu 17 Dec: They planned the weekend."))
        #expect(!text.contains("the old trip"), "only the latest three")
        #expect(RecentForGuidance.conversations([], today: today) == nil)
    }

    @Test func onlyTheLastFewDaysOfEntriesGo() throws {
        func entry(_ id: String, _ day: String, _ text: String) -> RecallItem {
            RecallItem(source: .chroniclesEntry, sourceID: id, text: text, date: Day.date(day).map { $0.addingTimeInterval(12 * 3600) }, label: "Journal")
        }
        let items = [
            entry("1", "2026-12-18", "Started the new painting this morning."),
            entry("2", "2026-12-17", "Dinner with friends downtown."),
            entry("3", "2026-12-11", "A week-old entry about the move."),
        ]
        let text = try #require(RecentForGuidance.entries(items, today: today))
        #expect(text.contains("Started the new painting") && text.contains("Dinner with friends"))
        #expect(!text.contains("week-old"))
        let painting = try #require(text.range(of: "Started the new painting"))
        let dinner = try #require(text.range(of: "Dinner with friends"))
        #expect(painting.lowerBound < dinner.lowerBound)
    }

    @Test func theGuidanceStepIsToldRecentComesFirst() {
        #expect(TurnPrep.instructions(companionName: "Sam", personName: "Alex").contains("What is recent comes first"))
    }
}
