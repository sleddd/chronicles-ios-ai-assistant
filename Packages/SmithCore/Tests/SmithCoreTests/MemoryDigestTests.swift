import Foundation
import Testing
@testable import SmithCore

@Suite struct MemoryDigestTests {
    private func makeMetadata(_ evidence: MemoryMetadata.Evidence? = nil, kinds: [String]? = nil,
                      state: MemoryMetadata.State? = nil, significance: MemoryMetadata.Significance? = nil,
                      related: [UUID]? = nil) -> MemoryMetadata {
        var metadata = MemoryMetadata()
        metadata.evidence = evidence; metadata.kinds = kinds; metadata.state = state; metadata.significance = significance; metadata.relatedIDs = related
        return metadata
    }

    @Test func theCoreHoldsStyleAndOpenThreadsOnlyTheRestIsRecalled() throws {
        var store = AboutYouStore()
        let own = store.remember("I find tidal patterns fascinating", category: .smith)
        let style = store.remember("Prefers short replies in the morning", category: .style)
        let thread = store.remember("Unfinished: which bridge design to sketch next", category: .aboutYou,
                                metadata: makeMetadata(kinds: ["prospective"], state: .unresolved))
        let moment = store.remember("Finished the first marathon", category: .aboutYou, metadata: makeMetadata(significance: .meaningful))
        let ordinary = store.remember("Owns a blue bicycle", category: .aboutYou)
        let secret = store.remember("A private matter", category: .sensitive)
        let opening = try #require(MemoryDigest.opening(store: store, conversations: []))
        for shown in [style, thread] {
            #expect(opening.text.contains(shown.text))
            #expect(opening.noteIDs.contains(shown.id))
        }
        // Recalled when they fit, not inserted at the start; the private never
        for left in [own, moment, ordinary, secret] { #expect(!opening.text.contains(left.text)) }
        #expect(opening.text.hasPrefix(MemoryDigest.header))
        #expect(MemoryDigest.opening(store: AboutYouStore(), conversations: []) == nil)
    }

    @Test func theCoreTakesTheLastConversationOnly() throws {
        let summaries = (1...5).map { day in ConversationSummary(day: "2026-12-0\(day)", text: "Talked about topic \(day).",
                                                                 at: Date(timeIntervalSince1970: Double(day) * 1000), noteIDs: []) }
        let opening = try #require(MemoryDigest.opening(store: AboutYouStore(), conversations: summaries))
        #expect(opening.text.contains("It was about: Talked about topic 5."))
        #expect(!opening.text.contains("topic 4"))
        #expect(opening.summaryIDs.count == 1)
    }

    @Test func deletingANoteHidesOnlyTheSummariesThatDrewOnIt() {
        var store = AboutYouStore()
        let keep = store.remember("Plays the cello on weekends", category: .likes)
        let drop = store.remember("Visited the observatory last spring", category: .aboutYou)
        let withNote = ConversationSummary(day: "2026-12-01", text: "Talked about music.", noteIDs: [drop.id])
        let resembling = ConversationSummary(day: "2026-12-02", text: "Talked about the observatory visit last spring.", noteIDs: [])
        let other = ConversationSummary(day: "2026-12-03", text: "Talked about cello practice.", noteIDs: [keep.id])
        let legacy = ConversationSummary(day: "2026-11-01", text: "An older conversation.", at: Date(timeIntervalSince1970: 0))
        let gone = store.delete(drop.id)!
        let linked = SummaryLinks.link([withNote, resembling, other, legacy], toDeleted: [gone])
        let visible = MemoryDigest.visibleSummaries(linked, store: store).map(\.day)
        #expect(visible == ["2026-12-03"])
        // Undo brings them back (with nothing deleted, the older one is back too)
        store.undoDelete(gone)
        #expect(Set(MemoryDigest.visibleSummaries(linked, store: store).map(\.day)) == ["2026-11-01", "2026-12-01", "2026-12-02", "2026-12-03"])
    }

    @Test func summaryNoteLinksSyncThroughChronicles() throws {
        let id = UUID()
        let summary = ConversationSummary(day: "2026-12-01", text: "Talked about music.", noteIDs: [id])
        let entry = SmithRecord.conversation(summary).entry(topicID: 1)
        let back = try #require(SmithRecord.from(content: entry.content, metadata: entry.metadata, topic: SmithTopics.conversations,
                                                 entryID: 1, updatedAt: summary.updatedAt))
        guard case .conversation(let restored) = back else { Issue.record("not a conversation"); return }
        #expect(restored.noteIDs == [id])
    }

    @Test func wrapUpOnlySummarizes() throws {
        let wrapUp = try #require(WrapUp.parse(#"{"summary":"Talked about bridges; left open which one to sketch."}"#))
        #expect(wrapUp.summary == "Talked about bridges; left open which one to sketch.")
        // The summary and open threads only: other memories are formed during the conversation
        #expect(WrapUp.schema["properties"]?.object?.keys.sorted() == ["open_threads", "settled", "summary"])
        #expect(WrapUp.instructions(name: "Alex").contains("AI companion, Alex"))
        #expect(!WrapUp.instructions(name: "Alex").contains("assistant"))
    }

    @Test func atMostFiveOpenThreadsAtTheStart() throws {
        var store = AboutYouStore()
        for number in 1...9 {
            store.remember("Unfinished thread \(number)", category: .aboutYou, metadata: makeMetadata(kinds: ["prospective"], state: .unresolved))
        }
        let opening = try #require(MemoryDigest.opening(store: store, conversations: [])).text
        #expect(opening.components(separatedBy: "Unfinished thread ").count - 1 == MemoryDigest.openThreadLimit)
    }
}

@Suite struct ReplyGuidanceMemoryTests {
    @Test func datesAreCountedFromTodayWithTheDayItself() {
        #expect(Day.ago("2026-12-12", today: "2026-12-12") == "today")
        #expect(Day.ago("2026-12-11", today: "2026-12-12") == "yesterday, Fri 11 Dec")
        #expect(Day.ago("2026-12-09", today: "2026-12-12") == "3 days ago, Wed 9 Dec")
        #expect(Day.ago("2026-11-20", today: "2026-12-12") == "3 weeks ago, Fri 20 Nov")
        #expect(Day.long("2026-12-12") == "Saturday 12 December 2026")
        let guidance = ReplyGuidance(today: "2026-12-12", recalled: ["Planted tomatoes (3 days ago, Wed 9 Dec)"]).text(companionName: "Sam", personName: "Alex")
        #expect(guidance.contains("dates as they read here are counted from today, Saturday 12 December 2026"))
    }

    @Test func aConversationSavedAgainTodayIsStillAboutTheDayItWasHad() {
        let now = ISO8601DateFormatter().date(from: "2026-12-12T15:00:00Z")!
        let utc = TimeZone(identifier: "UTC")!
        let resaved = ConversationSummary(day: "2026-12-11", text: "They talked about dinner.", at: now)
        #expect(MemoryDigest.lastConversation([resaved], store: AboutYouStore(), now: now, timeZone: utc)?.when == "yesterday, Fri 11 Dec")
    }

    @Test func theLastConversationEndsAtASentenceNeverMidWord() {
        let long = "They planned the garden. " + String(repeating: "They talked about seeds and soil. ", count: 20)
        let ended = MemoryDigest.endedAtSentence(long, within: 120)
        #expect(ended.hasSuffix(".") && ended.count <= 120)
        let oneSentence = String(repeating: "word ", count: 80)
        let cut = MemoryDigest.endedAtSentence(oneSentence, within: 50)
        #expect(cut.hasSuffix("word…") && cut.count <= 51)
        #expect(MemoryDigest.endedAtSentence("Short.", within: 50) == "Short.")
    }

    @Test func aRecalledItemIsOneShortLineWithWhereAndWhen() throws {
        let entry = RecallItem(source: .chroniclesEntry, sourceID: "7", text: "Went to the concert.\nIt was great.",
                               date: Date(timeIntervalSince1970: 40 * 86_400), label: "Journal")
        // Dated from today, with the day itself as the frame of reference
        let entryDay = Day.key(for: try #require(entry.date))
        let line = RecallIndex.briefLine(entry, today: Day.addDays(entryDay, 3))
        #expect(line == "Went to the concert. It was great. (their Journal entry, 3 days ago, \(Day.short(entryDay)))")
        #expect(RecallIndex.briefLine(entry, today: entryDay).hasSuffix("(their Journal entry, today)"))
        #expect(!line.contains("\n"))
    }
}


