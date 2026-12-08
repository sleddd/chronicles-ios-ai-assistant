import Foundation
import Testing
@testable import SmithCore

@Suite struct MemoryDigestTests {
    private func meta(_ evidence: MemoryMetadata.Evidence? = nil, kinds: [String]? = nil,
                      state: MemoryMetadata.State? = nil, significance: MemoryMetadata.Significance? = nil,
                      related: [UUID]? = nil) -> MemoryMetadata {
        var m = MemoryMetadata()
        m.evidence = evidence; m.kinds = kinds; m.state = state; m.significance = significance; m.relatedIDs = related
        return m
    }

    @Test func openingHoldsOwnViewsStyleThreadsAndMeaningfulButNotPrivateOrPast() throws {
        var a = AboutYouStore()
        let own = a.remember("I find tidal patterns fascinating", category: .smith)
        let style = a.remember("Prefers short replies in the morning", category: .style)
        let thread = a.remember("Unfinished: which bridge design to sketch next", category: .aboutYou,
                                metadata: meta(kinds: ["prospective"], state: .unresolved))
        let moment = a.remember("Finished the first marathon", category: .aboutYou, metadata: meta(significance: .meaningful))
        let ordinary = a.remember("Owns a blue bicycle", category: .aboutYou)
        let past = a.remember("I used to dislike jazz", category: .smith, metadata: meta(state: .superseded))
        let secret = a.remember("A private matter", category: .sensitive)
        let opening = try #require(MemoryDigest.opening(store: a, conversations: []))
        for f in [own, style, thread, moment] {
            #expect(opening.text.contains(f.text))
            #expect(opening.noteIDs.contains(f.id))
        }
        for f in [ordinary, past, secret] { #expect(!opening.text.contains(f.text)) }
        #expect(opening.text.hasPrefix(MemoryDigest.header))
        #expect(MemoryDigest.opening(store: AboutYouStore(), conversations: []) == nil)
    }

    @Test func openingIsBoundedAndTakesRecentSummaries() throws {
        var a = AboutYouStore()
        for i in 0..<60 { a.remember("I keep thinking about idea number \(i) " + String(repeating: "x", count: 200), category: .smith) }
        let summaries = (1...5).map { ConversationSummary(day: "2026-12-0\($0)", text: "Talked about topic \($0).",
                                                          at: Date(timeIntervalSince1970: Double($0) * 1000), noteIDs: []) }
        let opening = try #require(MemoryDigest.opening(store: a, conversations: summaries, maxCharacters: 4000))
        #expect(opening.text.count < 5000)
        #expect(opening.noteIDs.count <= 12)
        #expect(opening.text.contains("Talked about topic 5.") || opening.summaryIDs.isEmpty)
        #expect(!opening.text.contains("Talked about topic 1."))
    }

    @Test func matchesNeedSpecificOrSeveralWordsAndBringLinkedNotes() throws {
        var a = AboutYouStore()
        let music = a.remember("Talked about medieval polyphony and choirs", category: .aboutYou)
        let linked = a.remember("I wonder whether stone vaults shaped how chants were written", category: .smith,
                                metadata: meta(.reflection, kinds: ["associative"], related: [music.id]))
        let unrelated = a.remember("Owns a blue bicycle", category: .aboutYou)
        let hit = try #require(MemoryDigest.matches(store: a, conversations: [], message: "I heard some polyphony today", excluding: []))
        #expect(hit.ids.contains(music.id) && hit.ids.contains(linked.id))
        #expect(!hit.ids.contains(unrelated.id))
        // A short common word alone isn't enough
        #expect(MemoryDigest.matches(store: a, conversations: [], message: "the blue one", excluding: []) == nil)
        // Already shown in this conversation: not again
        #expect(MemoryDigest.matches(store: a, conversations: [], message: "polyphony again", excluding: hit.ids) == nil)
    }

    @Test func deletingANoteHidesOnlyTheSummariesThatDrewOnIt() {
        var a = AboutYouStore()
        let keep = a.remember("Plays the cello on weekends", category: .likes)
        let drop = a.remember("Visited the observatory last spring", category: .aboutYou)
        let withNote = ConversationSummary(day: "2026-12-01", text: "Talked about music.", noteIDs: [drop.id])
        let resembling = ConversationSummary(day: "2026-12-02", text: "Talked about the observatory visit last spring.", noteIDs: [])
        let other = ConversationSummary(day: "2026-12-03", text: "Talked about cello practice.", noteIDs: [keep.id])
        let legacy = ConversationSummary(day: "2026-11-01", text: "An older conversation.", at: Date(timeIntervalSince1970: 0))
        let gone = a.delete(drop.id)!
        let linked = SummaryLinks.link([withNote, resembling, other, legacy], toDeleted: [gone])
        let visible = MemoryDigest.visibleSummaries(linked, store: a).map(\.day)
        #expect(visible == ["2026-12-03"])
        // Undo brings them back (with nothing deleted, the older one is back too)
        a.undoDelete(gone)
        #expect(Set(MemoryDigest.visibleSummaries(linked, store: a).map(\.day)) == ["2026-11-01", "2026-12-01", "2026-12-02", "2026-12-03"])
    }

    @Test func summaryNoteLinksSyncThroughChronicles() throws {
        let id = UUID()
        let s = ConversationSummary(day: "2026-12-01", text: "Talked about music.", noteIDs: [id])
        let entry = SmithRecord.conversation(s).entry(topicID: 1)
        let back = try #require(SmithRecord.from(content: entry.content, metadata: entry.metadata, topic: SmithTopics.conversations,
                                                 entryID: 1, updatedAt: s.updatedAt))
        guard case .conversation(let c) = back else { Issue.record("not a conversation"); return }
        #expect(c.noteIDs == [id])
    }

    @Test func wrapUpKeepsOwnViewsAndThreadsTagged() throws {
        let r = try #require(WrapUp.parse(#"{"summary":"Talked about bridges.","facts":[],"own":["I like suspension bridges best"],"threads":["Unfinished: which bridge to sketch"]}"#))
        var a = AboutYouStore()
        let added = a.suggestNotes(r.notes)
        #expect(added.count == 2)
        let own = try #require(added.first { $0.aboutSmith })
        #expect(own.metadata?.evidence == .explicit && own.metadata?.kinds == ["autobiographical"])
        let thread = try #require(added.first { !$0.aboutSmith })
        #expect(thread.metadata?.state == .unresolved && thread.sectionName == "Unfinished threads")
        // Said again in other words: not saved twice
        #expect(a.suggestNotes(r.notes).isEmpty)
        #expect(WrapUp.instructions(name: "Alex").contains("AI companion, Alex"))
        #expect(!WrapUp.instructions(name: "Alex").contains("assistant"))
    }

    @Test func promptCarriesTheMemorySectionOnce() {
        let text = PersonaPrompt.sharedInstructions
        #expect(text.components(separatedBy: "Memory and identity development").count == 2)
        #expect(text.contains("Familiarity is expressed through understanding and natural engagement rather than continual demonstrations of recall."))
        #expect(text.contains("Your identity is informed by your memory without being confined to it."))
    }
}
