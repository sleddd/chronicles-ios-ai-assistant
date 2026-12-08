import Foundation
import Testing
@testable import SmithCore

@Suite struct PersonaTests {
    @Test func invariantAcrossEveryProfile() {
        var context = SmithContext(name: "Alex", snapshot: nil, journalDigest: nil, aboutYou: nil,
                                   recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        #expect(CompanionPersona.allCases.count == 8)
        for profile in CompanionPersona.allCases {
            context.persona = profile
            let text = context.stableBlocks(spoken: false).map(\.text).joined()
            #expect(text.hasPrefix("Your name is Alex."))
            for required in [PersonaPrompt.freedFromAssistant, PersonaPrompt.baseExpression, profile.prompt] {
                #expect(text.components(separatedBy: required).count == 2)
            }
            #expect(text.contains("A quick request can get a quick confirmation."))
            #expect(!text.contains("take the initiative to reconnect with me personally"))
            #expect(!text.contains("For spoken delivery,"))
            for other in CompanionPersona.allCases where other != profile {
                #expect(!text.contains(other.prompt))
            }
        }
    }

    @Test func nextTurnSendsNewProfileWithPriorHistory() async throws {
        var context = SmithContext(name: "Alex", snapshot: nil, journalDigest: nil, aboutYou: nil,
                                   recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        context.persona = .puterJ
        let first = ConversationPromptSnapshot.resolve(previous: nil, context: context, spoken: false)
        let transport = RecordingTransport(replies: [SSE.toolCall(id: "clock1", name: "current_time", input: "{}"),
                                                    SSE.textReply("It is time for rehearsal."), SSE.textReply("I remember rehearsal.")])
        let runner = ChatRunner(transport: transport, tools: [CurrentTimeTool()])
        let request = ClaudeRequest(model: .sonnet, system: first.blocks, messages: [["role": "user", "content": "Time for rehearsal?"]])
        context.persona = .enterprise
        let result = try await runner.run(request) { _ in }
        let next = ConversationPromptSnapshot.resolve(previous: first, context: context, spoken: false)
        var second = request
        second.system = next.blocks
        second.messages = result.messages + [["role": "user", "content": "Where were we?"]]
        _ = try await runner.run(second) { _ in }
        let bodies = try transport.bodies.map { try JSONValue.parse(Data($0.utf8)) }
        try #require(bodies.count == 3)
        #expect(bodies[0]["system"] == bodies[1]["system"])
        #expect(bodies[1]["system"]?.array?.first?["text"]?.string?.contains(CompanionPersona.puterJ.prompt) == true)
        #expect(bodies[2]["system"]?.array?.first?["text"]?.string?.contains(CompanionPersona.enterprise.prompt) == true)
        #expect(bodies[2]["messages"]?.array == second.messages)
        for provider in [AIProvider.openai, .gemini] {
            let body = OpenAIFormat.body(second, model: "fixture", provider: provider)
            #expect(body["messages"]?.array?.first?["content"]?.string == next.blocks.first?.text)
        }
        #expect(ConverseFormat.body(second, model: "fixture")["system"]?.array?.first?["text"]?.string == next.blocks.first?.text)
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
