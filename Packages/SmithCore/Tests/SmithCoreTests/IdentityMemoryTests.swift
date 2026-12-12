import Testing
import Foundation
@testable import SmithCore

/// Phases 6 and 7: identity context in the prompt, encounter detection and recording, the
/// note_discovery tool, and the journal's file format. All interests and notes are neutral
/// made-up examples.
enum IdentityFixtures {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    static let day: TimeInterval = 24 * 60 * 60

    static func identity(shared: [String] = ["history", "music"], complementary: [String] = ["astronomy"],
                         independent: [String] = ["chess"], pursuits: [String] = ["How the night sky guided early navigators"],
                         values: [String] = ["honesty", "intellectual independence", "compassion"]) -> CompanionIdentity {
        CompanionIdentity(seed: 7, generatedAt: start, personality: .sam, linguisticProfileID: "plainspoken",
                          sharedInterests: shared, complementaryInterests: complementary, independentInterests: independent,
                          aestheticTastes: ["simplicity and elegance"], values: values, pursuits: pursuits,
                          explicitPreferences: [], explicitDislikes: [])
    }

    /// A deterministic conversation id from a number.
    static func conversation(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012x", number)) ?? UUID()
    }

    static func note(_ interestIDs: [String], kind: IdentityDevelopment.Kind = .discovery, dayOffset: Double) -> IdentityDevelopment {
        IdentityDevelopment(date: start.addingTimeInterval(dayOffset * day), kind: kind, text: "Something about \(interestIDs.joined(separator: " and ")).",
                            relatedInterestIDs: interestIDs, evidence: "")
    }
}

@Suite struct IdentityDetectionTests {
    @Test func findsNamesAndAliasesOnWordBoundaries() {
        #expect(IdentityEncounters.detect(in: "I watched a film about BIRDS and the Ocean.") == ["film_tv", "ornithology", "oceanography"])
        #expect(IdentityEncounters.detect(in: "Maths, then some chess.") == ["mathematics", "chess"])
        #expect(IdentityEncounters.detect(in: "Is there any art in it?") == ["art_design"])
    }

    @Test func noSubstringFalsePositives() {
        #expect(IdentityEncounters.detect(in: "Let's start the party; prehistory is smart.").isEmpty)
        #expect(IdentityEncounters.detect(in: "a cartoon about sporty heartbeats").isEmpty)
        #expect(IdentityEncounters.detect(in: "").isEmpty)
    }

    @Test func everydayAliasesAreNotCounted() {
        #expect(IdentityEncounters.detect(in: "What type of space do you need? This rocks. The weather is grey.").isEmpty)
        #expect(IdentityEncounters.detect(in: "typography and astronomy") == ["typography", "astronomy"])
    }

    @Test func longestSpellingWins() {
        #expect(IdentityEncounters.detect(in: "the history of science is odd") == ["history_of_science"])
        #expect(IdentityEncounters.detect(in: "art and design") == ["art_design"])
        #expect(IdentityEncounters.detect(in: "music, more music") == ["music"])
    }
}

@Suite struct IdentityRecordingTests {
    @Test func recordingDedupesPerConversationInterestAndSide() {
        let conversation = IdentityFixtures.conversation(1)
        var journal = IdentityJournal()
        journal = IdentityEncounters.recording(["chess", "poetry"], conversationID: conversation, at: IdentityFixtures.start, raisedByPerson: true, in: journal)
        journal = IdentityEncounters.recording(["chess"], conversationID: conversation, at: IdentityFixtures.start, raisedByPerson: true, in: journal)
        journal = IdentityEncounters.recording(["chess"], conversationID: conversation, at: IdentityFixtures.start, raisedByPerson: false, in: journal)
        journal = IdentityEncounters.recording(["chess"], conversationID: IdentityFixtures.conversation(2), at: IdentityFixtures.start, raisedByPerson: true, in: journal)
        #expect(journal.encounters.count == 4)
        #expect(journal.encounters.filter { encounter in encounter.interestID == "chess" }.count == 3)
    }

    @Test func recordingKeepsTheNewestUpToTheLimit() {
        var journal = IdentityJournal()
        for number in 0..<(IdentityJournal.encounterLimit + 25) {
            journal = IdentityEncounters.recording(["chess"], conversationID: IdentityFixtures.conversation(number),
                                                   at: IdentityFixtures.start, raisedByPerson: true, in: journal)
        }
        #expect(journal.encounters.count == IdentityJournal.encounterLimit)
        #expect(journal.encounters.first?.conversationID == IdentityFixtures.conversation(25))
    }

    @Test func notingKeepsTheNewestUpToTheLimit() {
        var journal = IdentityJournal()
        for number in 0..<(IdentityJournal.developmentLimit + 5) {
            journal = IdentityEncounters.noting(IdentityFixtures.note(["chess"], dayOffset: Double(number)), in: journal)
        }
        #expect(journal.developments.count == IdentityJournal.developmentLimit)
        #expect(journal.developments.first?.date == IdentityFixtures.start.addingTimeInterval(5 * IdentityFixtures.day))
    }
}

/// Collects what the tool records, for checking.
actor RecordedNotes {
    var notes: [(kind: IdentityDevelopment.Kind, text: String, interestIDs: [String])] = []
    func add(_ kind: IdentityDevelopment.Kind, _ text: String, _ interestIDs: [String]) { notes.append((kind, text, interestIDs)) }
}

@Suite struct NoteDiscoveryToolTests {
    func tool(_ recorded: RecordedNotes, succeeds: Bool = true) -> NoteDiscoveryTool {
        NoteDiscoveryTool { kind, text, interestIDs in
            await recorded.add(kind, text, interestIDs)
            return succeeds
        }
    }

    @Test func recordsAValidDiscoveryWithInterestIDs() async throws {
        let recorded = RecordedNotes()
        let reply = try await tool(recorded).run(["kind": "discovery", "text": "  Tide tables were among the first printed forecasts.  ",
                                                  "interests": ["oceans", "Not A Known Interest", "maths"]])
        #expect(reply == IdentityTexts.noteSaved)
        let notes = await recorded.notes
        #expect(notes.count == 1)
        #expect(notes.first?.kind == .discovery)
        #expect(notes.first?.text == "Tide tables were among the first printed forecasts.")
        #expect(notes.first?.interestIDs == ["oceanography", "mathematics"])
    }

    @Test func interestsNamedInTheTextCountWhenNoneAreGiven() async throws {
        let recorded = RecordedNotes()
        _ = try await tool(recorded).run(["kind": "view", "text": "Chess openings read like folklore passed down."])
        #expect(await recorded.notes.first?.interestIDs == ["chess", "folklore"])
    }

    @Test func rejectsBadInput() async throws {
        let recorded = RecordedNotes()
        let noteTool = tool(recorded)
        #expect(try await noteTool.run(["kind": "newInterest", "text": "Took up chess."]) == IdentityTexts.noteRejectedKind)
        #expect(try await noteTool.run(["text": "No kind."]) == IdentityTexts.noteRejectedKind)
        #expect(try await noteTool.run(["kind": "view", "text": "   "]) == IdentityTexts.noteRejectedEmpty)
        let tooLong = String(repeating: "a", count: NoteDiscoveryTool.textLimit + 1)
        #expect(try await noteTool.run(["kind": "view", "text": .string(tooLong)]) == IdentityTexts.noteRejectedLength)
        #expect(await recorded.notes.isEmpty)
        #expect(try await tool(recorded, succeeds: false).run(["kind": "view", "text": "Fine."]) == IdentityTexts.noteNotSaved)
    }

    @Test func changesDataSoTheUntrustedTextGateApplies() {
        let noteTool = tool(RecordedNotes())
        #expect(noteTool.name == "note_discovery")
        #expect(noteTool.changesData)
        #expect(noteTool.changesData(for: ["kind": "view", "text": "x"]))
        #expect(!noteTool.readsUntrustedText)
        #expect(noteTool.description.contains("memory tool"))
    }
}

@Suite struct IdentityContextTests {
    @Test func stableTextStatesFactsCompactly() {
        let identity = IdentityFixtures.identity(values: ["compassion"])
        let text = IdentityContext.stableText(identity: identity, companionName: "Sam", personName: "Alex")
        #expect(text.hasPrefix("Who Sam is:"))
        #expect(text.contains("- Interests shared with Alex: history and music."))
        #expect(text.contains("- Interests Sam brings: astronomy."))
        #expect(text.contains("- Interests entirely Sam's own: chess."))
        #expect(text.contains("- Tastes: simplicity and elegance."))
        // The invariants are always there, even when the stored values lack them
        #expect(text.contains("- Values: honesty, intellectual independence and compassion."))
        #expect(!text.contains("{"))
        let wordCount = text.split { character in character.isWhitespace }.count
        #expect(wordCount >= 30 && wordCount <= 100)
        #expect(!text.lowercased().contains("bring them up"))
        #expect(!text.lowercased().contains("should"))
    }

    @Test func stableTextSkipsEmptyKindsAndFallsBackForTheName() {
        let identity = IdentityFixtures.identity(complementary: [], independent: [])
        let text = IdentityContext.stableText(identity: identity, companionName: "Sam", personName: "  ")
        #expect(text.contains("shared with the person"))
        #expect(!text.contains("brings"))
        #expect(!text.contains("entirely"))
    }

    @Test func stableTextIncludesInterestsAddedByReflection() {
        var identity = IdentityFixtures.identity()
        identity.independentInterests.append("ornithology")
        #expect(IdentityContext.stableText(identity: identity, companionName: "Sam", personName: nil).contains("chess and ornithology"))
    }

    @Test func momentTextNamesTouchedInterestsOnly() {
        var identity = IdentityFixtures.identity()
        identity.sharedInterests.append("bird migration")
        let moment = IdentityContext.momentText(identity: identity, message: "Saw a chess book on bird migration and stars")
        #expect(moment == "This message touches your interest in bird migration, astronomy and chess.")
    }

    @Test func momentTextIsNilWithNothingToSay() {
        let identity = IdentityFixtures.identity()
        #expect(IdentityContext.momentText(identity: identity, message: "Let's start on the report.") == nil)
        #expect(IdentityContext.momentText(identity: identity, message: "Poetry tonight?") == nil)
        #expect(IdentityContext.momentText(identity: identity, message: "Some history") == "This message touches your interest in history.")
    }

}

@Suite struct IdentityJournalFormatTests {
    @Test func roundTrips() throws {
        var journal = IdentityJournal(lastReflection: IdentityFixtures.start, recentPursuits: ["First question"])
        journal = IdentityEncounters.recording(["chess"], conversationID: IdentityFixtures.conversation(1), at: IdentityFixtures.start, raisedByPerson: false, in: journal)
        journal = IdentityEncounters.noting(IdentityFixtures.note(["chess"], kind: .view, dayOffset: 1), in: journal)
        let decoded = try JSONDecoder().decode(IdentityJournal.self, from: JSONEncoder().encode(journal))
        #expect(decoded == journal)
    }

    @Test func anOlderFileWithoutNewFieldsStillOpens() throws {
        let olderFile = Data(#"{"encounters":[],"developments":[],"lastChange":0}"#.utf8)
        let decoded = try JSONDecoder().decode(IdentityJournal.self, from: olderFile)
        #expect(decoded.recentPursuits.isEmpty)
        #expect(decoded.lastReflection == nil)
        #expect(decoded.lastChange == Date(timeIntervalSinceReferenceDate: 0))
        #expect(try JSONDecoder().decode(IdentityJournal.self, from: Data("{}".utf8)) == IdentityJournal())
    }
}
