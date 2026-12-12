import Testing
import Foundation
@testable import SmithCore

/// Phase 8: reflection's evidence thresholds, rate limits and caps. The fixture companion holds
/// history and music (shared), astronomy (brought) and chess (its own).
@Suite struct IdentityReflectionTests {
    let start = IdentityFixtures.start
    let day = IdentityFixtures.day

    func date(_ dayOffset: Double) -> Date { start.addingTimeInterval(dayOffset * day) }

    /// The interest came up once in each conversation, on these days.
    func journal(_ interestID: String, onDays days: [Double], notesOnDays noteDays: [Double],
                 into existing: IdentityJournal = IdentityJournal(), firstConversation: Int = 0) -> IdentityJournal {
        var journal = existing
        for (index, dayOffset) in days.enumerated() {
            journal = IdentityEncounters.recording([interestID], conversationID: IdentityFixtures.conversation(firstConversation + index),
                                                   at: date(dayOffset), raisedByPerson: index.isMultiple(of: 2), in: journal)
        }
        for noteDay in noteDays {
            journal = IdentityEncounters.noting(IdentityFixtures.note([interestID], dayOffset: noteDay), in: journal)
        }
        return journal
    }

    @Test func aRelatedInterestWithEnoughEvidenceIsIntegrated() {
        let identity = IdentityFixtures.identity()
        let evidence = journal("ornithology", onDays: [0, 4, 8, 12], notesOnDays: [5, 9])
        let result = IdentityReflection.reflect(identity: identity, journal: evidence, now: date(13))
        #expect(result.identity.independentInterests == ["chess", "ornithology"])
        #expect(result.changes.count == 1)
        let change = result.changes.first
        #expect(change?.kind == .newInterest)
        #expect(change?.text == "Took up ornithology as an interest of its own.")
        #expect(change?.relatedInterestIDs == ["ornithology"])
        #expect(change?.evidence == "came up in 4 conversations over 12 days; 2 discoveries; close to its interest in music")
        #expect(result.journal.developments.last == change)
        #expect(result.journal.lastChange == date(13))
        #expect(result.journal.lastReflection == date(13))
        // Everything else is retained
        #expect(result.identity.sharedInterests == identity.sharedInterests)
        #expect(result.identity.personality == identity.personality)
        #expect(result.identity.values == identity.values)
        #expect(result.identity.linguisticProfileID == identity.linguisticProfileID)
    }

    @Test func insufficientEvidenceRetainsTheIdentity() {
        let identity = IdentityFixtures.identity()
        let cases: [IdentityJournal] = [
            journal("ornithology", onDays: [0, 3, 6], notesOnDays: [5]),      // spans only 6 days
            journal("ornithology", onDays: [0, 8], notesOnDays: [5]),         // two conversations
            journal("ornithology", onDays: [0, 4, 8, 12], notesOnDays: []),   // no discovery or view
        ]
        for evidence in cases {
            let result = IdentityReflection.reflect(identity: identity, journal: evidence, now: date(14))
            #expect(result.identity == identity)
            #expect(result.changes.isEmpty)
            #expect(result.journal.lastReflection == date(14))
            #expect(result.journal.lastChange == nil)
        }
    }

    @Test func manyMentionsInOneConversationAreOneConversation() {
        var evidence = IdentityJournal()
        for mention in 0..<50 {
            evidence = IdentityEncounters.recording(["fermentation"], conversationID: IdentityFixtures.conversation(1),
                                                    at: date(Double(mention) / 100), raisedByPerson: true, in: evidence)
        }
        #expect(evidence.encounters.count == 1)
    }

    @Test func anUnrelatedInterestNeedsTwiceTheEvidence() {
        let identity = IdentityFixtures.identity()
        let modest = journal("fermentation", onDays: [0, 4, 8], notesOnDays: [5])
        #expect(IdentityReflection.reflect(identity: identity, journal: modest, now: date(10)).changes.isEmpty)
        let strong = journal("fermentation", onDays: [0, 2, 4, 6, 8, 10], notesOnDays: [3, 9])
        let result = IdentityReflection.reflect(identity: identity, journal: strong, now: date(11))
        #expect(result.identity.independentInterests.contains("fermentation"))
        #expect(result.changes.first?.evidence == "came up in 6 conversations over 10 days; 2 discoveries")
    }

    @Test func runsAtMostOnceADayAndChangesAtMostOnceAWeek() {
        let identity = IdentityFixtures.identity()
        var evidence = journal("ornithology", onDays: [0, 4, 8], notesOnDays: [5])
        evidence = journal("mythology", onDays: [1, 5, 9], notesOnDays: [6], into: evidence, firstConversation: 100)
        let first = IdentityReflection.reflect(identity: identity, journal: evidence, now: date(10))
        #expect(first.changes.count == 1)

        // Twelve hours later: reflection doesn't run at all
        let tooSoon = IdentityReflection.reflect(identity: first.identity, journal: first.journal, now: date(10.5))
        #expect(tooSoon.journal == first.journal)
        #expect(tooSoon.changes.isEmpty)

        // Three days later it runs, but the other candidate waits out the week
        let withinWeek = IdentityReflection.reflect(identity: first.identity, journal: first.journal, now: date(13))
        #expect(withinWeek.changes.isEmpty)
        #expect(withinWeek.identity == first.identity)
        #expect(withinWeek.journal.lastReflection == date(13))

        let nextWeek = IdentityReflection.reflect(identity: withinWeek.identity, journal: withinWeek.journal, now: date(17))
        #expect(nextWeek.changes.count == 1)
        #expect(Set(nextWeek.identity.independentInterests) == ["chess", "ornithology", "mythology"])
    }

    @Test func aFullIdentityIsRetainedNotReplaced() {
        let ownInterests = ["astronomy", "poetry", "chess", "geology", "jazz", "logic", "sailing", "puzzles",
                            "mythology", "architecture", "cooking", "painting"]
        #expect(ownInterests.count == IdentityReflection.ownInterestLimit)
        let identity = IdentityFixtures.identity(complementary: Array(ownInterests.prefix(6)), independent: Array(ownInterests.suffix(6)))
        let evidence = journal("ornithology", onDays: [0, 4, 8, 12, 16], notesOnDays: [5, 9, 13])
        let result = IdentityReflection.reflect(identity: identity, journal: evidence, now: date(17))
        #expect(result.changes.isEmpty)
        #expect(result.identity == identity)
    }

    @Test func oldEvidenceFallsOutsideTheWindow() {
        let identity = IdentityFixtures.identity()
        let evidence = journal("ornithology", onDays: [0, 4, 8], notesOnDays: [5])
        let result = IdentityReflection.reflect(identity: identity, journal: evidence, now: date(8 + 91))
        #expect(result.changes.isEmpty)
    }

    @Test func notesLinkingTwoOfItsInterestsNeverAddAQuestion() {
        let identity = IdentityFixtures.identity(pursuits: [])
        var evidence = IdentityJournal()
        for noteDay in [0.0, 8, 12] {
            evidence = IdentityEncounters.noting(IdentityFixtures.note(["astronomy", "history"], dayOffset: noteDay), in: evidence)
        }
        let result = IdentityReflection.reflect(identity: identity, journal: evidence, now: date(13))
        #expect(result.identity.pursuits.isEmpty)
        #expect(!result.changes.contains { change in change.kind == .newPursuit })
    }

    @Test func noteKindsFromReflectionAreNotEvidence() {
        // A recorded change mentioning an interest is not a discovery about it
        let identity = IdentityFixtures.identity()
        var evidence = journal("ornithology", onDays: [0, 4, 8], notesOnDays: [])
        evidence = IdentityEncounters.noting(IdentityFixtures.note(["ornithology"], kind: .newInterest, dayOffset: 5), in: evidence)
        #expect(IdentityReflection.reflect(identity: identity, journal: evidence, now: date(9)).changes.isEmpty)
    }
}
