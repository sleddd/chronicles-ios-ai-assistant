import Foundation
import Testing
@testable import SmithCore

@Suite struct PersonaTests {
    @Test func selectedCharacterReplacesDefaultAndKeepsChosenName() {
        var context = SmithContext(name: "Alex", snapshot: nil, journalDigest: nil, aboutYou: nil,
                                   recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        let original = context.stableBlocks(spoken: false).map(\.text).joined()
        #expect(original == "Your name is Alex.\n\n" + PersonaPrompt.freedFromAssistant)

        context.persona = .puterJ
        let selected = context.stableBlocks(spoken: false).map(\.text).joined()
        #expect(selected == "Your name is Alex.\n\n" + PersonaPrompt.puterJ)
        #expect(!selected.contains(PersonaPrompt.freedFromAssistant))

        context.persona = .none
        #expect(context.stableBlocks(spoken: false).map(\.text).joined() == "Your name is Alex.")
        context.persona = .puterJ
        context.bare = true
        #expect(context.stableBlocks(spoken: false).map(\.text).joined() == "Your name is Alex.")
    }

    @Test func puterSpokenDeliveryFollowsVoiceCapabilities() throws {
        var context = SmithContext(snapshot: nil, journalDigest: nil, aboutYou: nil,
                                   recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        context.persona = .puterJ
        let direction = try #require(CompanionPersona.puterJ.spokenDirection)
        #expect(!context.stableBlocks(spoken: false).map(\.text).joined().contains(direction))
        let plain = context.stableBlocks(spoken: true).map(\.text).joined()
        #expect(plain.contains(direction))
        #expect(plain.contains(PersonaPrompt.plainSpeech))
        #expect(!plain.contains(PersonaPrompt.voiceCues))

        context.expressiveVoice = true
        let expressive = context.stableBlocks(spoken: true).map(\.text).joined()
        #expect(expressive.contains(direction))
        #expect(expressive.contains(PersonaPrompt.voiceCues))
        #expect(!expressive.contains(PersonaPrompt.plainSpeech))
    }

    @Test func savedPersonaIdentifiersRoundTrip() throws {
        for persona in CompanionPersona.allCases {
            let encoded = try JSONEncoder().encode(persona)
            #expect(try JSONDecoder().decode(CompanionPersona.self, from: encoded) == persona)
        }
        #expect(try JSONDecoder().decode(CompanionPersona.self, from: Data("\"puterJ\"".utf8)) == .puterJ)
    }
}
