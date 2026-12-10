import Foundation
import Testing
@testable import SmithCore

@Suite struct ChroniclesMemorySyncTests {
    @Test func desktopAndIOSExchangeProvenanceAndRevisions() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        var desktop = AboutYouStore()
        let event = desktop.remember("We discussed cathedral acoustics.", category: .aboutYou, at: date)
        var metadata = MemoryMetadata()
        metadata.relatedIDs = [event.id]
        metadata.evidence = .reflection
        metadata.subject = .companion
        metadata.kinds = ["reflective", "intellectual"]
        let thought = desktop.remember("I enjoy studying reverberation.", category: .smith, metadata: metadata, at: date)
        desktop.revise(thought.id, text: "I am particularly interested in echoes.", at: date)
        let outgoing = SmithMerge.plan(remote: [], local: desktop.facts.map(SmithRecord.fact), base: [:]).create
        let wire = try outgoing.enumerated().map { index, record in
            let entry = record.entry(topicID: 7)
            let restored = try #require(SmithRecord.from(content: entry.content, metadata: entry.metadata,
                                                         topic: SmithTopics.memories, entryID: index, updatedAt: date))
            #expect(restored.fingerprint == record.fingerprint)
            return RemoteSmithRecord(entryID: index, record: restored, owned: true)
        }
        let incoming = SmithMerge.plan(remote: wire, local: [], base: [:])
        var ios = AboutYouStore()
        ios.facts = incoming.keep.compactMap { record in if case .fact(let fact) = record { fact } else { nil } }
        #expect(ios.facts == desktop.facts)
        #expect(MemoryRecall.select(ios, query: "echoes").map(\.id).contains(event.id))
        #expect(ios.facts.last?.revisions?.first?.text == thought.text)
        let base = Dictionary(uniqueKeysWithValues: outgoing.map { ($0.id, $0.fingerprint) })
        ios.delete(event.id)
        #expect(SmithMerge.plan(remote: wire, local: ios.facts.map(SmithRecord.fact), base: base).delete.count == 2)
        #expect(SmithMerge.plan(remote: [], local: outgoing, base: base).keep.isEmpty)
    }
}
