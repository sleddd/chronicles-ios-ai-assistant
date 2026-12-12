import Testing
import Foundation
@testable import SmithCore

/// The linguistic personality library: thirteen voices that change how Sam puts things into
/// words, never what Sam thinks, feels or values.
@Suite struct LinguisticLibraryTests {
    func library() throws -> LinguisticLibrary { try #require(LinguisticLibrary.bundled) }

    @Test func theBundledLibraryHasThirteenVoicesAndSixtyFiveExamples() throws {
        let library = try library()
        #expect(library.profiles.count == 13)
        #expect(library.profiles.reduce(0) { total, profile in total + profile.verbal.examples.count } == 65)
        #expect(library.orderedProfiles.map(\.order) == Array(1...13))
        #expect(library.sharedScenarios.map(\.id) == ["frustration", "technical_explanation", "disagreement", "disappointment", "amusement"])
        // Every example answers a shared situation, and every voice answers all five
        for profile in library.profiles {
            #expect(Set(profile.verbal.examples.map(\.scenarioID)) == Set(library.sharedScenarios.map(\.id)), "\(profile.id)")
        }
    }

    @Test func theCompiledVoiceCarriesItsAnchorConstraintsAndResolvedExamples() throws {
        let library = try library()
        let wry = try #require(library.profile(id: "wry"))
        let text = LinguisticPrompt.text(library: library, profile: wry, spoken: false)
        #expect(text.hasPrefix("## Linguistic identity\n\n" + library.sharedInstruction + "\n\n" + wry.verbal.anchor))
        #expect(text.contains(wry.verbal.constraints))
        #expect(text.contains("""
            Context: Join light humor about the books accumulating while shelf space stays the same.
            User: I bought another book. I have absolutely nowhere to put it.
            Response: The books have evidently adopted an expansionist policy. The shelves, regrettably, have not.
            """))
        #expect(!text.contains("## Vocal articulation"))
        // Only the selected voice is loaded
        #expect(!text.contains(try #require(library.profile(id: "kinetic")).verbal.anchor))
    }

    @Test func spokenRepliesAddVocalAndNonverbalGuidance() throws {
        let library = try library()
        let kinetic = try #require(library.profile(id: "kinetic"))
        let text = LinguisticPrompt.text(library: library, profile: kinetic, spoken: true)
        #expect(text.contains("## Vocal articulation\n\n" + kinetic.vocal.guidance))
        #expect(text.contains("## Non-verbal articulation\n\n" + kinetic.nonverbal.guidance))
    }

    @Test func theSelectedVoiceFollowsWhoIsWhoAndSwitchingRebuildsTheInstructions() throws {
        var context = SmithContext(name: "Sam", snapshot: nil, journalDigest: nil, aboutYou: nil, recentConversations: [],
                                   concerns: [], freshnessNote: nil, privateBillIDs: [])
        let withoutVoice = ConversationPromptSnapshot(context: context, spoken: false)
        #expect(!withoutVoice.blocks.map(\.text).joined().contains("## Linguistic identity"))
        context.linguisticProfileID = "plainspoken"
        #expect(!withoutVoice.matches(context: context, spoken: false))
        let blocks = context.stableBlocks(spoken: false).map(\.text)
        #expect(blocks[0].hasPrefix("You are Sam, an AI companion talking with the person.\n\nSam always takes the conversational lead"))
        #expect(blocks[1].hasPrefix("## Linguistic identity"))
        // An id the library doesn't know applies no voice
        context.linguisticProfileID = "no-such-voice"
        #expect(!context.stableBlocks(spoken: false).map(\.text).joined().contains("## Linguistic identity"))
    }
}
