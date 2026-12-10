import Foundation
import Testing
@testable import SmithCore

/// Memory upkeep: only proposals that hold up are applied, nothing distinct is merged away,
/// and a merge is not a correction.
@Suite struct MemoryMaintenanceTests {
    let now = ISO8601DateFormatter().date(from: "2026-11-25T14:00:00Z")!

    func shortID(_ fact: Fact) -> String { AboutYouStore.shortID(fact) }
    func operations(_ json: String, _ store: AboutYouStore) -> [MemoryMaintenance.Operation] { MemoryMaintenance.validated(json, store: store) }

    @Test func dueOnlyWhenMemoryChangedAndAWeekPassed() {
        var store = AboutYouStore()
        #expect(!MemoryMaintenance.due(store, now: now))
        store.remember("Likes tea", category: .likes, at: now)
        store.remember("Plays chess", category: .aboutYou, at: now)
        #expect(MemoryMaintenance.due(store, now: now))
        MemoryMaintenance.apply([], to: &store, at: now)
        #expect(store.lastMaintained == now && store.lastMaintenance == [])
        let later = now.addingTimeInterval(8 * 86_400)
        #expect(!MemoryMaintenance.due(store, now: later))   // nothing changed since
        store.remember("Plays the cello", category: .aboutYou, at: now.addingTimeInterval(86_400))
        #expect(!MemoryMaintenance.due(store, now: now.addingTimeInterval(2 * 86_400)))   // too soon
        #expect(MemoryMaintenance.due(store, now: later))
    }

    @Test func proposalsThatDontHoldUpAreDropped() {
        var store = AboutYouStore()
        let tea = store.remember("Likes green tea in the morning", category: .likes)
        let tea2 = store.remember("Likes green tea most mornings", category: .likes)
        let chess = store.remember("Plays chess on Sundays", category: .aboutYou)
        var eventMetadata = MemoryMetadata(); eventMetadata.occurredAt = now
        let trip = store.remember("Visited the coast in spring", category: .aboutYou, metadata: eventMetadata)
        store.setTags(trip.id, ["event"])
        let trip2 = store.remember("Visited the coast in spring again", category: .aboutYou, metadata: eventMetadata)
        store.setTags(trip2.id, ["event"])
        // Unknown ids, events, and things that don't say the same
        #expect(operations(#"{"operations":[{"op":"merge","ids":["\#(shortID(tea))","ffffffff"],"reason":"x"}]}"#, store).isEmpty)
        #expect(operations(#"{"operations":[{"op":"merge","ids":["\#(shortID(trip))","\#(shortID(trip2))"],"reason":"x"}]}"#, store).isEmpty)
        #expect(operations(#"{"operations":[{"op":"merge","ids":["\#(shortID(tea))","\#(shortID(chess))"],"reason":"x"}]}"#, store).isEmpty)
        // A genuine duplicate goes through, and one memory isn't touched twice in a pass
        let both = operations(#"{"operations":[{"op":"merge","ids":["\#(shortID(tea))","\#(shortID(tea2))"],"reason":"same"},{"op":"historical","ids":["\#(shortID(tea2))"],"reason":"x"}]}"#, store)
        #expect(both == [.merge(keep: tea.id, remove: [tea2.id], text: nil)])
        #expect(operations("not json", store).isEmpty)
    }

    @Test func whatTheyWroteIsKeptInTheirWords() {
        var store = AboutYouStore()
        let mine = store.remember("Likes green tea in the morning", category: .likes)
        store.add("Green tea in the morning", category: .likes)
        let theirs = store.facts.last!
        let validatedOperations = operations(#"{"operations":[{"op":"merge","ids":["\#(shortID(mine))","\#(shortID(theirs))"],"text":"Enjoys green tea each morning","reason":"same"}]}"#, store)
        #expect(validatedOperations == [.merge(keep: theirs.id, remove: [mine.id], text: nil)])
        store.add("Green tea, mornings", category: .likes)
        let theirs2 = store.facts.last!
        #expect(operations(#"{"operations":[{"op":"merge","ids":["\#(shortID(theirs))","\#(shortID(theirs2))"],"reason":"same"}]}"#, store).isEmpty)
    }

    @Test func supersedingNeedsANewerCurrentMemory() {
        var store = AboutYouStore()
        let old = store.remember("Works in a garden studio", category: .aboutYou, at: now)
        let new = store.remember("Works from a shared office", category: .aboutYou, at: now.addingTimeInterval(60))
        #expect(operations(#"{"operations":[{"op":"superseded","ids":["\#(shortID(new))"],"by":"\#(shortID(old))","reason":"x"}]}"#, store).isEmpty)
        let validatedOperations = operations(#"{"operations":[{"op":"superseded","ids":["\#(shortID(old))"],"by":"\#(shortID(new))","reason":"moved"}]}"#, store)
        #expect(validatedOperations == [.state([old.id], .superseded, supersededBy: new.id)])
        MemoryMaintenance.apply(validatedOperations, to: &store, at: now)
        #expect(store.facts.first { $0.id == old.id }?.metadata?.state == .superseded)
        #expect(store.facts.count == 2)   // history is marked, never deleted
        #expect(store.lastMaintenance == ["Marked 1 memory superseded."])
    }

    @Test func aMergeKeepsWhatWasBuiltOnTheDuplicateAndHidesNoSummary() {
        var store = AboutYouStore()
        let keep = store.remember("Likes green tea in the morning", category: .likes)
        let duplicate = store.remember("Likes green tea most mornings", category: .likes)
        store.setTags(duplicate.id, ["preference", "tea"])
        var reflectionMetadata = MemoryMetadata(); reflectionMetadata.evidence = .reflection; reflectionMetadata.relatedIDs = [duplicate.id]
        let reflection = store.remember("Their tea ritual seems to anchor the day", category: .smith, metadata: reflectionMetadata)
        let summary = ConversationSummary(day: "2026-11-25", text: "Talked about green tea most mornings.", noteIDs: [duplicate.id])

        MemoryMaintenance.apply([.merge(keep: keep.id, remove: [duplicate.id], text: nil)], to: &store, at: now)
        #expect(!store.facts.contains { $0.id == duplicate.id })
        // The reflection survives, now linked to the kept memory, which carries the duplicate's tags
        #expect(store.facts.first { $0.id == reflection.id }?.metadata?.relatedIDs == [keep.id])
        let kept = store.facts.first { $0.id == keep.id }
        #expect(kept?.tags?.contains("tea") == true && kept?.metadata?.mergedIDs == [duplicate.id])
        // Not a correction: nothing is counted as erased, so the summary stays
        #expect(store.erased.isEmpty && store.tombstones.count == 1)
        #expect(MemoryDigest.visibleSummaries([summary], store: store) == [summary])
        // Deleting the kept one erases what was merged into it too: then the summary is hidden
        store.delete(keep.id)
        // (and the reflection built on it goes with it, as with any deletion)
        #expect(Set(store.erased.map(\.id)) == [keep.id, duplicate.id, reflection.id])
        #expect(MemoryDigest.visibleSummaries([summary], store: store).isEmpty)
    }

    @Test func theRequestReadsMemoriesWithWhatMattersForUpkeep() throws {
        var store = AboutYouStore()
        store.add("Green tea in the morning", category: .likes)
        let maintenanceRequest = try #require(MemoryMaintenance.request(store, model: .sonnet, name: "Sam"))
        #expect(maintenanceRequest.countsRefusals == false)
        #expect(MemoryMaintenance.input(store).contains("written by the person"))
        #expect(MemoryMaintenance.instructions(name: "Sam").contains("Proposing nothing is often right."))
    }
}
