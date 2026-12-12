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

    @Test func openingHoldsOwnViewsStyleThreadsAndMeaningfulButNotPrivateOrPast() throws {
        var store = AboutYouStore()
        let own = store.remember("I find tidal patterns fascinating", category: .smith)
        let style = store.remember("Prefers short replies in the morning", category: .style)
        let thread = store.remember("Unfinished: which bridge design to sketch next", category: .aboutYou,
                                metadata: makeMetadata(kinds: ["prospective"], state: .unresolved))
        let moment = store.remember("Finished the first marathon", category: .aboutYou, metadata: makeMetadata(significance: .meaningful))
        let ordinary = store.remember("Owns a blue bicycle", category: .aboutYou)
        let past = store.remember("I used to dislike jazz", category: .smith, metadata: makeMetadata(state: .superseded))
        let secret = store.remember("A private matter", category: .sensitive)
        let opening = try #require(MemoryDigest.opening(store: store, conversations: []))
        // An ordinary memory comes in as an insight; the past and the private never do
        for shown in [own, style, thread, moment, ordinary] {
            #expect(opening.text.contains(shown.text))
            #expect(opening.noteIDs.contains(shown.id))
        }
        for left in [past, secret] { #expect(!opening.text.contains(left.text)) }
        #expect(opening.text.hasPrefix(MemoryDigest.header))
        #expect(MemoryDigest.opening(store: AboutYouStore(), conversations: []) == nil)
    }

    @Test func openingIsBoundedAndTakesRecentSummaries() throws {
        var store = AboutYouStore()
        for ideaNumber in 0..<60 { store.remember("I keep thinking about idea number \(ideaNumber) " + String(repeating: "x", count: 200), category: .smith) }
        let summaries = (1...5).map { day in ConversationSummary(day: "2026-12-0\(day)", text: "Talked about topic \(day).",
                                                          at: Date(timeIntervalSince1970: Double(day) * 1000), noteIDs: []) }
        let opening = try #require(MemoryDigest.opening(store: store, conversations: summaries, maxCharacters: 4000))
        #expect(opening.text.count < 5000)
        #expect(opening.noteIDs.count <= 12)
        #expect(opening.text.contains("Talked about topic 5.") || opening.summaryIDs.isEmpty)
        #expect(!opening.text.contains("Talked about topic 1."))
    }

    @Test func matchesNeedSpecificOrSeveralWordsAndBringLinkedNotes() throws {
        var store = AboutYouStore()
        let music = store.remember("Talked about medieval polyphony and choirs", category: .aboutYou)
        let linked = store.remember("I wonder whether stone vaults shaped how chants were written", category: .smith,
                                metadata: makeMetadata(.reflection, kinds: ["associative"], related: [music.id]))
        let unrelated = store.remember("Owns a blue bicycle", category: .aboutYou)
        let hit = try #require(MemoryDigest.matches(store: store, conversations: [], message: "I heard some polyphony today", excluding: []))
        #expect(hit.ids.contains(music.id) && hit.ids.contains(linked.id))
        #expect(!hit.ids.contains(unrelated.id))
        // A short common word alone isn't enough
        #expect(MemoryDigest.matches(store: store, conversations: [], message: "the blue one", excluding: []) == nil)
        // Already shown in this conversation: not again
        #expect(MemoryDigest.matches(store: store, conversations: [], message: "polyphony again", excluding: hit.ids) == nil)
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

    @Test func tenOpenThreadsAndTenInsightsTakenInTurnAcrossKinds() throws {
        var store = AboutYouStore()
        for number in 1...14 {
            store.remember("Unfinished thread \(number)", category: .aboutYou, metadata: makeMetadata(kinds: ["prospective"], state: .unresolved))
        }
        for number in 1...12 { store.remember("Background fact \(number)", category: .aboutYou) }
        for number in 1...3 { store.remember("Likes thing \(number)", category: .likes) }
        let opening = try #require(MemoryDigest.opening(store: store, conversations: [])).text
        let threads = opening.components(separatedBy: "Unfinished thread ").count - 1
        #expect(threads == MemoryDigest.openThreadLimit)
        #expect(opening.contains("Insights about the user:"))
        let insights = (opening.components(separatedBy: "Background fact ").count - 1) + (opening.components(separatedBy: "Likes thing ").count - 1)
        #expect(insights == MemoryDigest.insightLimit)
        // Taken in turn: all three likes make it in beside the many background facts
        #expect(opening.components(separatedBy: "Likes thing ").count - 1 == 3)
    }
}

