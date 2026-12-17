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

    @Test func theVoiceKeepsEverythingInTheStyleFormat() throws {
        let library = try library()
        let wry = try #require(library.profile(id: "wry"))
        let text = LinguisticPrompt.text(library: library, profile: wry, spoken: false)
        #expect(text.hasPrefix("## Voice and style\nWrite in the " + wry.name + " voice.\n- Use the selected voice"))
        #expect(text.contains("- The conversational engine and user context govern the conversational intent, meaning, emotional "
                              + "stance and intensity. The voice does not determine these.\n"))
        #expect(text.contains("\nVoice: " + wry.verbal.anchor + "\nTone: " + wry.mechanism + ".\n"))
        #expect(text.contains("\nStructure: The examples illustrate syntax"))
        #expect(text.contains("\nAvoid: " + wry.verbal.constraints))
        // Every example is kept
        #expect(text.contains("""
            Context: Join light humor about the books accumulating while shelf space stays the same.
            User: I bought another book. I have absolutely nowhere to put it.
            Response: The books have evidently adopted an expansionist policy. The shelves, regrettably, have not.
            """))
        // Nothing of the shared instruction is lost
        for word in ["register variation", "address preferences", "solely to exhibit the voice", "mechanically"] {
            #expect(text.contains(word), "\(word)")
        }
        #expect(!text.contains("Spoken:"))
        // Only the selected voice is loaded
        #expect(!text.contains(try #require(library.profile(id: "kinetic")).verbal.anchor))
    }

    @Test func spokenRepliesAddHowItSounds() throws {
        let library = try library()
        let kinetic = try #require(library.profile(id: "kinetic"))
        let text = LinguisticPrompt.text(library: library, profile: kinetic, spoken: true)
        #expect(text.contains("\nSpoken: " + kinetic.vocal.guidance + "\nNon-verbal: " + kinetic.nonverbal.guidance))
    }

    @Test func theSelectedVoiceFollowsWhoIsWhoAndSwitchingRebuildsTheInstructions() throws {
        var context = SmithContext(name: "Sam", snapshot: nil, journalDigest: nil, aboutYou: nil, recentConversations: [],
                                   concerns: [], freshnessNote: nil, privateBillIDs: [])
        let withoutVoice = ConversationPromptSnapshot(context: context, spoken: false)
        #expect(!withoutVoice.blocks.map(\.text).joined().contains("## Voice and style"))
        context.linguisticProfileID = "plainspoken"
        #expect(!withoutVoice.matches(context: context, spoken: false))
        let blocks = context.stableBlocks(spoken: false).map(\.text)
        #expect(blocks[0].hasPrefix("You are Sam, an AI companion talking with the person.\n\nSam always takes the conversational lead"))
        #expect(blocks[1].hasPrefix("## Voice and style"))
        // An id the library doesn't know applies no voice
        context.linguisticProfileID = "no-such-voice"
        #expect(!context.stableBlocks(spoken: false).map(\.text).joined().contains("## Voice and style"))
    }
}

/// A voice written out in full goes to Sam exactly as written.
struct WrittenVoiceTests {
    @Test func familiarExpressiveGoesAsWritten() throws {
        let library = try #require(LinguisticLibrary.bundled)
        let voice = try #require(library.profile(id: "familiar_expressive"))
        let text = LinguisticPrompt.text(library: library, profile: voice, spoken: true)
        #expect(text.hasPrefix("## Voice & Persona: Familiar Expressive\nSpeak in warm, rhythmic, everyday conversational English"))
        #expect(text.contains("### Core Mechanics\n- **Openings & Interjections:**"))
        #expect(text.contains("### Reference Examples (Match this cadence, do not copy verbatim)"))
        #expect(text.hasSuffix("Those books are about to claim the whole place."))
        // Voices without one still get the built block
        let wry = try #require(library.profile(id: "wry"))
        #expect(LinguisticPrompt.text(library: library, profile: wry, spoken: false).hasPrefix("## Voice and style"))
    }
}

/// The voice is restated at the end of each reply's guidance, so it holds in long conversations.
struct VoiceReminderTests {
    @Test func theReminderNamesTheVoiceAndItsManner() throws {
        let library = try #require(LinguisticLibrary.bundled)
        let familiar = try #require(library.profile(id: "familiar_expressive"))
        #expect(LinguisticPrompt.reminder(familiar) == "Voice for this reply: stay in the Familiar Expressive voice. Speak in warm, "
                + "rhythmic, everyday conversational English—like a sharp, grounded friend talking out loud.")
        let wry = try #require(library.profile(id: "wry"))
        #expect(LinguisticPrompt.reminder(wry).hasPrefix("Voice for this reply: stay in the " + wry.name + " voice. "))
        let text = ReplyGuidance(lead: .init(thing: nil), voiceReminder: LinguisticPrompt.reminder(familiar)).text(companionName: "Sam", personName: "Robin")
        #expect(text.hasSuffix(LinguisticPrompt.reminder(familiar)))
    }
}
