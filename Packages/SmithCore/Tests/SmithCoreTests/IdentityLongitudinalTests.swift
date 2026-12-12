import Testing
import Foundation
@testable import SmithCore

/// Phase 9: longitudinal validation. Six months of simulated conversations (a seeded stream of
/// interests coming up, and the companion's own discoveries and views), with reflection once a
/// day, checked for continuity, individuality and compatibility. No network; all neutral,
/// made-up subjects.
@Suite struct IdentityLongitudinalTests {
    static let day: TimeInterval = 24 * 60 * 60
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    static let simulatedDays = 182
    static let weeks = simulatedDays / 7

    /// One simulated day: one conversation, the interests that came up in it and who raised
    /// them, and the notes the companion made.
    struct SimulatedDay {
        let conversationID: UUID
        let date: Date
        let topics: [(interestID: String, raisedByPerson: Bool)]
        let notes: [(kind: IdentityDevelopment.Kind, interestIDs: [String])]
    }

    /// Subjects that come up, some far more often than others (repeated entries weigh more).
    static let topicPool = [
        "ornithology", "ornithology", "ornithology", "botany", "botany", "poetry", "poetry", "chess",
        "fermentation", "astronomy", "history", "music", "linguistics", "geology", "sailing", "jazz",
        "cartography", "tea_culture", "etymology", "mythology", "ecology", "typography", "logic",
    ]

    /// The same seeded experiences, whichever companion lives them.
    static func experiences(seed: UInt64) -> [SimulatedDay] {
        var random = IdentityRandom(seed: seed)
        return (0..<simulatedDays).map { dayNumber in
            let topicCount = random.integer(in: 1...3)
            var topicIDs: [String] = []
            while topicIDs.count < topicCount {
                if let topicID = random.pick(topicPool), !topicIDs.contains(topicID) { topicIDs.append(topicID) }
            }
            let topics = topicIDs.map { topicID in (interestID: topicID, raisedByPerson: random.integer(below: 2) == 0) }
            var notes: [(kind: IdentityDevelopment.Kind, interestIDs: [String])] = []
            if random.unitFraction() < 0.35 {
                let kind: IdentityDevelopment.Kind = random.integer(below: 2) == 0 ? .discovery : .view
                notes.append((kind, Array(random.shuffled(topicIDs).prefix(2))))
            }
            return SimulatedDay(conversationID: IdentityFixtures.conversation(dayNumber),
                                date: start.addingTimeInterval(Double(dayNumber) * day + 10 * 60 * 60),
                                topics: topics, notes: notes)
        }
    }

    struct Outcome {
        let identity: CompanionIdentity
        let journal: IdentityJournal
        let changes: [IdentityDevelopment]
    }

    /// Lives through the days: records encounters and notes, reflects each evening.
    static func live(_ identity: CompanionIdentity, through days: [SimulatedDay]) -> Outcome {
        var current = identity
        var journal = IdentityJournal()
        var changes: [IdentityDevelopment] = []
        for simulatedDay in days {
            for topic in simulatedDay.topics {
                journal = IdentityEncounters.recording([topic.interestID], conversationID: simulatedDay.conversationID,
                                                       at: simulatedDay.date, raisedByPerson: topic.raisedByPerson, in: journal)
            }
            for note in simulatedDay.notes {
                journal = IdentityEncounters.noting(IdentityDevelopment(date: simulatedDay.date, kind: note.kind, text: "A note.",
                                                                        relatedInterestIDs: note.interestIDs, evidence: ""), in: journal)
            }
            let reflected = IdentityReflection.reflect(identity: current, journal: journal, now: simulatedDay.date.addingTimeInterval(10 * 60 * 60))
            current = reflected.identity
            journal = reflected.journal
            changes += reflected.changes
        }
        return Outcome(identity: current, journal: journal, changes: changes)
    }

    static let answers = QuestionnaireAnswers(selections: [
        .subjects: ["history", "music", "nature", "literature", "science"],
        .valuedQualities: ["compassion", "curiosity"],
        .aesthetics: ["craftsmanship"],
        .individuality: ["complementary"],
    ], freeText: [.discoverThroughOthers: "astronomy, poetry"])

    static func companion(seed: UInt64) -> CompanionIdentity {
        IdentityGenerator.generate(profile: CompatibilityScoring.profile(from: answers), seed: seed, now: start)
    }

    static func allInterests(_ identity: CompanionIdentity) -> Set<String> {
        Set(identity.sharedInterests + identity.complementaryInterests + identity.independentInterests)
    }

    static func jaccard(_ first: Set<String>, _ second: Set<String>) -> Double {
        let union = first.union(second)
        return union.isEmpty ? 1 : Double(first.intersection(second).count) / Double(union.count)
    }

    // MARK: Continuity

    @Test(arguments: [UInt64(1), 2, 3, 4, 5])
    func continuityOverSixMonths(seed: UInt64) {
        let original = Self.companion(seed: seed)
        let outcome = Self.live(original, through: Self.experiences(seed: 2026))
        let identity = outcome.identity
        // Nothing it started with is lost
        #expect(identity.sharedInterests == original.sharedInterests)
        #expect(Array(identity.complementaryInterests.prefix(original.complementaryInterests.count)) == original.complementaryInterests)
        #expect(Array(identity.independentInterests.prefix(original.independentInterests.count)) == original.independentInterests)
        #expect(identity.pursuits == original.pursuits)
        // Gradual: at most one change a week, within the caps
        #expect(outcome.changes.count <= Self.weeks)
        for (earlier, later) in zip(outcome.changes, outcome.changes.dropFirst()) {
            #expect(later.date.timeIntervalSince(earlier.date) >= IdentityReflection.changeInterval)
        }
        #expect(identity.complementaryInterests.count + identity.independentInterests.count <= IdentityReflection.ownInterestLimit)
        // Every change has its evidence, and the record documents it
        for change in outcome.changes {
            #expect(!change.evidence.isEmpty)
            #expect(outcome.journal.developments.contains(change))
        }
        let addedInterests = identity.independentInterests.count - original.independentInterests.count
        print("Longitudinal seed \(seed): \(outcome.changes.count) changes in \(Self.weeks) weeks " +
              "(+\(addedInterests) interests); own interests " +
              "\(original.complementaryInterests.count + original.independentInterests.count)→" +
              "\(identity.complementaryInterests.count + identity.independentInterests.count)")
    }

    // MARK: Compatibility

    @Test(arguments: [UInt64(1), 2, 3])
    func compatibilityIsNeverEroded(seed: UInt64) {
        let original = Self.companion(seed: seed)
        var identity = original
        var journal = IdentityJournal()
        // Reflect every day, checking the invariants each time rather than only at the end
        for simulatedDay in Self.experiences(seed: 7) {
            for topic in simulatedDay.topics {
                journal = IdentityEncounters.recording([topic.interestID], conversationID: simulatedDay.conversationID,
                                                       at: simulatedDay.date, raisedByPerson: topic.raisedByPerson, in: journal)
            }
            for note in simulatedDay.notes {
                journal = IdentityEncounters.noting(IdentityDevelopment(date: simulatedDay.date, kind: note.kind, text: "A note.",
                                                                        relatedInterestIDs: note.interestIDs, evidence: ""), in: journal)
            }
            let previousShared = identity.sharedInterests
            let reflected = IdentityReflection.reflect(identity: identity, journal: journal, now: simulatedDay.date.addingTimeInterval(36_000))
            identity = reflected.identity
            journal = reflected.journal
            #expect(identity.sharedInterests.count >= previousShared.count)
            #expect(Set(previousShared).isSubset(of: Set(identity.sharedInterests)))
            #expect(identity.values == original.values)
            #expect(IdentityTaxonomy.invariantValues.allSatisfy { value in identity.values.contains(value) })
            #expect(identity.personality == original.personality)
            #expect(identity.linguisticProfileID == original.linguisticProfileID)
            #expect(identity.aestheticTastes == original.aestheticTastes)
            #expect(identity.explicitPreferences == original.explicitPreferences)
        }
    }

    // MARK: Individuality

    @Test func companionsFromTheSameAnswersStayDistinctIndividuals() {
        let experiences = Self.experiences(seed: 2026)
        let seedPairs: [(UInt64, UInt64)] = [(1, 2), (3, 4), (5, 6), (7, 8), (9, 10)]
        var finalSimilarities: [Double] = []
        for (firstSeed, secondSeed) in seedPairs {
            let first = Self.companion(seed: firstSeed), second = Self.companion(seed: secondSeed)
            let before = Self.jaccard(Self.allInterests(first), Self.allInterests(second))
            let firstAfter = Self.live(first, through: experiences).identity
            let secondAfter = Self.live(second, through: experiences).identity
            let after = Self.jaccard(Self.allInterests(firstAfter), Self.allInterests(secondAfter))
            finalSimilarities.append(after)
            print(String(format: "Individuality seeds %llu/%llu: interest Jaccard %.2f before, %.2f after six months", firstSeed, secondSeed, before, after))
            #expect(after < 0.8)
            #expect(firstAfter != secondAfter)
        }
        let average = finalSimilarities.reduce(0, +) / Double(finalSimilarities.count)
        print(String(format: "Individuality: average Jaccard after six months %.2f", average))
        #expect(average < 0.7)
    }

    // MARK: Resistance to bursts

    @Test func aBurstInOneConversationChangesNothing() {
        let original = Self.companion(seed: 1)
        let burstText = Array(repeating: "fermentation", count: 50).joined(separator: " and ")
        let conversation = IdentityFixtures.conversation(9_999)
        var journal = IdentityJournal()
        for _ in 0..<50 {
            journal = IdentityEncounters.recording(IdentityEncounters.detect(in: burstText), conversationID: conversation,
                                                   at: Self.start, raisedByPerson: true, in: journal)
        }
        // Even notes planted in that same conversation don't make it enough
        for _ in 0..<5 {
            journal = IdentityEncounters.noting(IdentityDevelopment(date: Self.start, kind: .discovery, text: "Fermentation.",
                                                                    relatedInterestIDs: ["fermentation"], evidence: ""), in: journal)
        }
        #expect(journal.encounters.count == 1)
        var identity = original
        for dayNumber in 1...30 {
            let reflected = IdentityReflection.reflect(identity: identity, journal: journal, now: Self.start.addingTimeInterval(Double(dayNumber) * Self.day))
            identity = reflected.identity
            journal = reflected.journal
            #expect(reflected.changes.isEmpty)
        }
        #expect(identity == original)
    }

    @Test func aBurstAcrossConversationsInOneDayChangesNothing() {
        let original = Self.companion(seed: 1)
        var journal = IdentityJournal()
        for conversationNumber in 0..<10 {
            journal = IdentityEncounters.recording(["fermentation"], conversationID: IdentityFixtures.conversation(conversationNumber),
                                                   at: Self.start.addingTimeInterval(Double(conversationNumber) * 600), raisedByPerson: true, in: journal)
            journal = IdentityEncounters.noting(IdentityDevelopment(date: Self.start, kind: .view, text: "Fermentation.",
                                                                    relatedInterestIDs: ["fermentation"], evidence: ""), in: journal)
        }
        let reflected = IdentityReflection.reflect(identity: original, journal: journal, now: Self.start.addingTimeInterval(Self.day * 2))
        #expect(reflected.changes.isEmpty)
        #expect(reflected.identity == original)
    }
}
