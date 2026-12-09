import Foundation
import Testing
@testable import SmithCore

/// Memory upkeep: only proposals that hold up are applied, nothing distinct is merged away,
/// and a merge is not a correction.
@Suite struct MemoryMaintenanceTests {
    let now = ISO8601DateFormatter().date(from: "2026-11-25T14:00:00Z")!

    func id(_ f: Fact) -> String { AboutYouStore.shortID(f) }
    func ops(_ json: String, _ store: AboutYouStore) -> [MemoryMaintenance.Operation] { MemoryMaintenance.validated(json, store: store) }

    @Test func dueOnlyWhenMemoryChangedAndAWeekPassed() {
        var a = AboutYouStore()
        #expect(!MemoryMaintenance.due(a, now: now))
        a.remember("Likes tea", category: .likes, at: now)
        a.remember("Plays chess", category: .aboutYou, at: now)
        #expect(MemoryMaintenance.due(a, now: now))
        MemoryMaintenance.apply([], to: &a, at: now)
        #expect(a.lastMaintained == now && a.lastMaintenance == [])
        let later = now.addingTimeInterval(8 * 86_400)
        #expect(!MemoryMaintenance.due(a, now: later))   // nothing changed since
        a.remember("Plays the cello", category: .aboutYou, at: now.addingTimeInterval(86_400))
        #expect(!MemoryMaintenance.due(a, now: now.addingTimeInterval(2 * 86_400)))   // too soon
        #expect(MemoryMaintenance.due(a, now: later))
    }

    @Test func proposalsThatDontHoldUpAreDropped() {
        var a = AboutYouStore()
        let tea = a.remember("Likes green tea in the morning", category: .likes)
        let tea2 = a.remember("Likes green tea most mornings", category: .likes)
        let chess = a.remember("Plays chess on Sundays", category: .aboutYou)
        var ev = MemoryMetadata(); ev.occurredAt = now
        let trip = a.remember("Visited the coast in spring", category: .aboutYou, metadata: ev)
        a.setTags(trip.id, ["event"])
        let trip2 = a.remember("Visited the coast in spring again", category: .aboutYou, metadata: ev)
        a.setTags(trip2.id, ["event"])
        // Unknown ids, events, and things that don't say the same
        #expect(ops(#"{"operations":[{"op":"merge","ids":["\#(id(tea))","ffffffff"],"reason":"x"}]}"#, a).isEmpty)
        #expect(ops(#"{"operations":[{"op":"merge","ids":["\#(id(trip))","\#(id(trip2))"],"reason":"x"}]}"#, a).isEmpty)
        #expect(ops(#"{"operations":[{"op":"merge","ids":["\#(id(tea))","\#(id(chess))"],"reason":"x"}]}"#, a).isEmpty)
        // A genuine duplicate goes through, and one memory isn't touched twice in a pass
        let both = ops(#"{"operations":[{"op":"merge","ids":["\#(id(tea))","\#(id(tea2))"],"reason":"same"},{"op":"historical","ids":["\#(id(tea2))"],"reason":"x"}]}"#, a)
        #expect(both == [.merge(keep: tea.id, remove: [tea2.id], text: nil)])
        #expect(ops("not json", a).isEmpty)
    }

    @Test func whatTheyWroteIsKeptInTheirWords() {
        var a = AboutYouStore()
        let mine = a.remember("Likes green tea in the morning", category: .likes)
        a.add("Green tea in the morning", category: .likes)
        let theirs = a.facts.last!
        let o = ops(#"{"operations":[{"op":"merge","ids":["\#(id(mine))","\#(id(theirs))"],"text":"Enjoys green tea each morning","reason":"same"}]}"#, a)
        #expect(o == [.merge(keep: theirs.id, remove: [mine.id], text: nil)])
        a.add("Green tea, mornings", category: .likes)
        let theirs2 = a.facts.last!
        #expect(ops(#"{"operations":[{"op":"merge","ids":["\#(id(theirs))","\#(id(theirs2))"],"reason":"same"}]}"#, a).isEmpty)
    }

    @Test func supersedingNeedsANewerCurrentMemory() {
        var a = AboutYouStore()
        let old = a.remember("Works in a garden studio", category: .aboutYou, at: now)
        let new = a.remember("Works from a shared office", category: .aboutYou, at: now.addingTimeInterval(60))
        #expect(ops(#"{"operations":[{"op":"superseded","ids":["\#(id(new))"],"by":"\#(id(old))","reason":"x"}]}"#, a).isEmpty)
        let o = ops(#"{"operations":[{"op":"superseded","ids":["\#(id(old))"],"by":"\#(id(new))","reason":"moved"}]}"#, a)
        #expect(o == [.state([old.id], .superseded, by: new.id)])
        MemoryMaintenance.apply(o, to: &a, at: now)
        #expect(a.facts.first { $0.id == old.id }?.metadata?.state == .superseded)
        #expect(a.facts.count == 2)   // history is marked, never deleted
        #expect(a.lastMaintenance == ["Marked 1 memory superseded."])
    }

    @Test func aMergeKeepsWhatWasBuiltOnTheDuplicateAndHidesNoSummary() {
        var a = AboutYouStore()
        let keep = a.remember("Likes green tea in the morning", category: .likes)
        let dup = a.remember("Likes green tea most mornings", category: .likes)
        a.setTags(dup.id, ["preference", "tea"])
        var r = MemoryMetadata(); r.evidence = .reflection; r.relatedIDs = [dup.id]
        let reflection = a.remember("Their tea ritual seems to anchor the day", category: .smith, metadata: r)
        let summary = ConversationSummary(day: "2026-11-25", text: "Talked about green tea most mornings.", noteIDs: [dup.id])

        MemoryMaintenance.apply([.merge(keep: keep.id, remove: [dup.id], text: nil)], to: &a, at: now)
        #expect(!a.facts.contains { $0.id == dup.id })
        // The reflection survives, now linked to the kept memory, which carries the duplicate's tags
        #expect(a.facts.first { $0.id == reflection.id }?.metadata?.relatedIDs == [keep.id])
        let kept = a.facts.first { $0.id == keep.id }
        #expect(kept?.tags?.contains("tea") == true && kept?.metadata?.mergedIDs == [dup.id])
        // Not a correction: nothing is counted as erased, so the summary stays
        #expect(a.erased.isEmpty && a.tombstones.count == 1)
        #expect(MemoryDigest.visibleSummaries([summary], store: a) == [summary])
        // Deleting the kept one erases what was merged into it too: then the summary is hidden
        a.delete(keep.id)
        // (and the reflection built on it goes with it, as with any deletion)
        #expect(Set(a.erased.map(\.id)) == [keep.id, dup.id, reflection.id])
        #expect(MemoryDigest.visibleSummaries([summary], store: a).isEmpty)
    }

    @Test func theRequestReadsMemoriesWithWhatMattersForUpkeep() throws {
        var a = AboutYouStore()
        a.add("Green tea in the morning", category: .likes)
        let req = try #require(MemoryMaintenance.request(a, model: .sonnet, name: "Sam"))
        #expect(req.countsRefusals == false)
        #expect(MemoryMaintenance.input(a).contains("written by the person"))
        #expect(MemoryMaintenance.instructions(name: "Sam").contains("Proposing nothing is often right."))
    }
}
