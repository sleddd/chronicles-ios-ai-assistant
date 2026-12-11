import Foundation
import Testing
@testable import SmithCore

/// Likeness on whole words that never counts an opposite as the same, and memory upkeep that
/// cannot merge into a different memory or supersede by one that is gone.
@Suite struct FixMemoryTests {
    let now = ISO8601DateFormatter().date(from: "2026-11-25T14:00:00Z")!

    func shortID(_ fact: Fact) -> String { AboutYouStore.shortID(fact) }

    // MARK: 2. likeness

    @Test func oppositesAreNeverTheSame() {
        #expect(AboutYouStore.likeness("Likes tea", "Dislikes tea") == 0)
        #expect(AboutYouStore.likeness("Happy with the new schedule", "Unhappy with the new schedule") == 0)
        #expect(AboutYouStore.likeness("Drinks coffee every morning", "No longer drinks coffee every morning") == 0)
        #expect(AboutYouStore.likeness("Drinks coffee every morning", "Doesn't drink coffee every morning") == 0)
        #expect(AboutYouStore.likeness("Drinks coffee every morning", "Does not drink coffee every morning") == 0)
        #expect(AboutYouStore.likeness("Doesn’t drink coffee", "Doesn't drink coffee") == 1)
    }

    @Test func containmentIsOnWholeWords() {
        #expect(AboutYouStore.likeness("Has a dog", "Has a dogwood tree") == 0)
        #expect(AboutYouStore.likeness("Plays the piano", "Plays the piano on weekends") == 1)
        #expect(AboutYouStore.likeness("Watches Star Trek", "Watches Star Trek, the original series") == 1)
        // A "t" that isn't "n't" is not a negation
        #expect(AboutYouStore.likeness("Wears a t-shirt to the gym", "Wears a t-shirt to the gym on Mondays") == 1)
        // Word roots still match across plurals
        #expect(AboutYouStore.likeness("Collects old maps and globes", "Collects old map prints") >= 0.6)
    }

    // MARK: 3. merged wording must still say what the kept memory said

    @Test func mergeTextMustBeLikeTheKeptMemory() {
        var store = AboutYouStore()
        let kept = store.remember("Likes green tea in the morning with honey and lemon", category: .likes, at: now)
        let other = store.remember("Likes green tea with honey most mornings", category: .likes, at: now)
        #expect(AboutYouStore.likeness(kept.text, other.text) >= MemoryMaintenance.sameMemoryLikeness)
        let drifted = "Green tea most mornings at the office desk"
        #expect(AboutYouStore.likeness(other.text, drifted) >= MemoryMaintenance.sameMemoryLikeness)
        #expect(AboutYouStore.likeness(kept.text, drifted) < MemoryMaintenance.sameMemoryLikeness)
        let rejected = MemoryMaintenance.validated(
            #"{"operations":[{"op":"merge","ids":["\#(shortID(kept))","\#(shortID(other))"],"text":"\#(drifted)","reason":"same"}]}"#, store: store)
        #expect(rejected.isEmpty)
        let faithful = "Likes green tea with honey and lemon most mornings"
        let accepted = MemoryMaintenance.validated(
            #"{"operations":[{"op":"merge","ids":["\#(shortID(kept))","\#(shortID(other))"],"text":"\#(faithful)","reason":"same"}]}"#, store: store)
        #expect(accepted == [.merge(keep: kept.id, remove: [other.id], text: faithful)])
    }

    // MARK: 4. superseding by a memory that is gone

    @Test func supersedeByAMemoryMergedAwayInThePassIsDropped() {
        var store = AboutYouStore()
        let older = store.remember("Works from the garden studio", category: .aboutYou, at: now.addingTimeInterval(-86_400))
        let kept = store.remember("Works from the shared office downtown", category: .aboutYou, at: now)
        let duplicate = store.remember("Works from the shared office downtown most days", category: .aboutYou, at: now)
        let operations = MemoryMaintenance.validated(#"""
            {"operations":[
              {"op":"merge","ids":["\#(shortID(kept))","\#(shortID(duplicate))"],"reason":"same"},
              {"op":"superseded","ids":["\#(shortID(older))"],"by":"\#(shortID(duplicate))","reason":"moved"}
            ]}
            """#, store: store)
        #expect(operations == [.merge(keep: kept.id, remove: [duplicate.id], text: nil)])
    }

    @Test func supersedeNeedsTheNewerMemoryToExist() {
        var store = AboutYouStore()
        let older = store.remember("Works from the garden studio", category: .aboutYou, at: now)
        let byMissing = store.supersede(older.id, by: UUID(), at: now)
        let bySelf = store.supersede(older.id, by: older.id, at: now)
        #expect(!byMissing && !bySelf)
        #expect(store.facts.first?.metadata?.state == nil)
        let done = MemoryMaintenance.apply([.state([older.id], .superseded, supersededBy: UUID())], to: &store, at: now)
        #expect(done.isEmpty)
        #expect(store.facts.first?.metadata?.state == nil)
        let newer = store.remember("Works from the shared office", category: .aboutYou, at: now)
        let marked = MemoryMaintenance.apply([.state([older.id], .superseded, supersededBy: newer.id)], to: &store, at: now)
        #expect(marked == ["Marked 1 memory superseded."])
        #expect(store.facts.first?.metadata?.state == .superseded)
    }
}
