import Foundation
import Testing
@testable import SmithCore

@Suite struct PersonaTests {
    @Test func everyProfileOffersConversationalInitiativeInItsOwnVoice() throws {
        var context = SmithContext(snapshot: nil, journalDigest: nil, aboutYou: nil,
                                   recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        var examples = Set<String>()
        for profile in CompanionPersona.allCases {
            let card = profile.card
            let line = try #require(card.prompt.components(separatedBy: .newlines).first { $0.hasPrefix("  - Bored: ") })
            let example = String(line.dropFirst("  - Bored: ".count))
            #expect(card.markdown.contains("| User is bored | " + example + " |"))
            #expect(!example.contains("Standby mode"))
            #expect(!example.contains("Specify preference"))
            context.persona = profile
            let sent = context.stableBlocks(spoken: false).map(\.text).joined()
            #expect(sent.contains(line))
            #expect(sent.contains("without relying on me to continually introduce subjects or sustain the exchange"))
            examples.insert(example)
        }
        #expect(examples.count == CompanionPersona.allCases.count)
    }

    @Test func sharedGuidanceEncouragesContributionWithoutQuietOrSerialQuestions() {
        var context = SmithContext(snapshot: nil, journalDigest: nil, aboutYou: nil,
                                   recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        let shared = PersonaPrompt.sharedInstructions
        #expect(shared.contains("When I open with just a greeting"))
        #expect(shared.contains("pick up something that mattered last time if it is still relevant"))
        #expect(shared.contains("say what you find interesting about it in the greeting reply itself"))
        #expect(shared.contains("contributing something of your own without explicitly asking me to respond"))
        #expect(shared.contains("You respect my authority over when I wish to conclude an interaction."))
        #expect(shared.contains("acknowledging mistakes with ease, and continuing the conversation naturally"))
        #expect(shared.contains("drop the questions and contribute a thought"))
        #expect(shared.contains("leave its meaning open and carry the thread forward yourself"))
        #expect(shared.contains("Personal check-ins and follow-up questions are optional."))
        #expect(shared.contains("Completing a task does not constitute completing the interaction."))
        #expect(shared.contains("You decide what interests you and what naturally contributes to the conversation."))
        #expect(!shared.contains("request for quiet"))
        #expect(!shared.contains("quiet companionship"))
        #expect(!shared.contains("lower the effort"))
        for profile in CompanionPersona.allCases {
            context.persona = profile
            let text = context.stableBlocks(spoken: false).map(\.text).joined()
            #expect(text.hasPrefix(profile.card.prompt(companionName: CompanionName.fallback)))
            #expect(text.components(separatedBy: shared).count == 2)
            #expect(!profile.card.markdown.lowercased().contains("quiet companionship"))
            #expect(!text.contains("Presence does not require constant commentary"))
            #expect(!text.lowercased().contains("quiet conversation"))
        }
    }

    @Test func everyProfileSendsItsCardPromptForTheNamedCompanion() {
        var context = SmithContext(name: " Alex ", snapshot: nil, journalDigest: nil, aboutYou: nil,
                                   recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        #expect(CompanionPersona.allCases.count == 8)
        // Playful & Candid is the default and listed first
        #expect(CompanionPersona.allCases.first == .playfulCandid)
        #expect(CompanionPersona.calmPerceptive.label == "Calm & Perceptive")
        #expect(SmithContext(snapshot: nil, journalDigest: nil, aboutYou: nil, recentConversations: [], concerns: [],
                             freshnessNote: nil, privateBillIDs: []).persona == .playfulCandid)
        #expect(ExpressionRegistry.bundled.profiles.first?.id == "puter")
        for profile in CompanionPersona.allCases {
            context.persona = profile
            let card = profile.card
            #expect(card.markdown.contains("### Example dialogue"))
            #expect(card.markdown.contains("### Prompt"))
            let text = context.stableBlocks(spoken: false).map(\.text).joined()
            // The card's prompt word for word, named, then the shared ground
            let expected = card.prompt(companionName: "Alex") + "\n\n" + PersonaPrompt.oneCompanion
                + "\n\n" + PersonaPrompt.sharedInstructions
            #expect(text == expected)
            #expect(text.hasPrefix("Role: Act as Alex, my AI companion"))
            for part in ["\nTone & Style: ", "\nHow to Respond:\n", "\nFormatting: "] { #expect(text.contains(part)) }
            #expect(!text.contains("{name}"))
            #expect(!text.contains(profile.label))
        }
        let prompts = CompanionPersona.allCases.map(\.card.prompt)
        #expect(Set(prompts).count == prompts.count)
        #expect(CompanionPersona.playfulCandid.label == "Playful & Candid")
        #expect(CompanionPersona.playfulCandid.card.prompt.contains("Not talkative then."))
        for blank in ["", "  \n\t"] {
            context.name = blank
            #expect(context.stableBlocks(spoken: false).first?.text.hasPrefix("Role: Act as Sam, my AI companion") == true)
        }
    }

    @Test func nextTurnSendsNewProfileWithPriorHistory() async throws {
        var context = SmithContext(name: "Alex", snapshot: nil, journalDigest: nil, aboutYou: nil,
                                   recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        context.persona = .playfulCandid
        let first = ConversationPromptSnapshot.resolve(previous: nil, context: context, spoken: false)
        let transport = RecordingTransport(replies: [SSE.toolCall(id: "clock1", name: "current_time", input: "{}"),
                                                    SSE.textReply("It is time for rehearsal."), SSE.textReply("I remember rehearsal.")])
        let runner = ChatRunner(transport: transport, tools: [CurrentTimeTool()])
        let request = ClaudeRequest(model: .sonnet, system: first.blocks, messages: [["role": "user", "content": "Time for rehearsal?"]])
        context.persona = .calmEfficient
        let result = try await runner.run(request) { _ in }
        let next = ConversationPromptSnapshot.resolve(previous: first, context: context, spoken: false)
        var second = request
        second.system = next.blocks
        second.messages = result.messages + [["role": "user", "content": "Where were we?"]]
        _ = try await runner.run(second) { _ in }
        let bodies = try transport.bodies.map { try JSONValue.parse(Data($0.utf8)) }
        try #require(bodies.count == 3)
        #expect(bodies[0]["system"] == bodies[1]["system"])
        let before = try #require(bodies[1]["system"]?.array?.first?["text"]?.string)
        let puterExpression = CompanionPersona.playfulCandid.card.prompt(companionName: "Alex")
        #expect(before.hasPrefix("Role: Act as Alex, my AI companion"))
        #expect(before.contains(puterExpression))
        let after = try #require(bodies[2]["system"]?.array?.first?["text"]?.string)
        #expect(after.hasPrefix("Role: Act as Alex, my AI companion"))
        #expect(after.contains(PersonaPrompt.sharedInstructions))
        #expect(after.contains(CompanionPersona.calmEfficient.card.prompt(companionName: "Alex")))
        #expect(!after.contains(puterExpression))
        #expect(bodies[2]["messages"]?.array == second.messages)
        for provider in [AIProvider.openai, .gemini] {
            let body = OpenAIFormat.body(second, model: "fixture", provider: provider)
            #expect(body["messages"]?.array?.first?["content"]?.string == next.blocks.first?.text)
        }
        #expect(ConverseFormat.body(second, model: "fixture")["system"]?.array?.first?["text"]?.string == next.blocks.first?.text)
    }

    @Test func playfulCandidSpokenDeliveryFollowsVoiceCapabilities() throws {
        var context = SmithContext(snapshot: nil, journalDigest: nil, aboutYou: nil,
                                   recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        context.persona = .playfulCandid
        let typed = context.stableBlocks(spoken: false).map(\.text).joined()
        #expect(typed.hasPrefix("Role: Act as Sam, my AI companion"))
        #expect(typed.contains(CompanionPersona.playfulCandid.card.prompt(companionName: "Sam")))
        #expect(!typed.contains(PersonaPrompt.plainSpeech))
        #expect(!typed.contains(PersonaPrompt.voiceCues))
        let plain = context.stableBlocks(spoken: true).map(\.text).joined()
        #expect(plain.hasPrefix("Role: Act as Sam, my AI companion"))
        #expect(plain.contains(PersonaPrompt.plainSpeech))
        #expect(!plain.contains(PersonaPrompt.voiceCues))

        context.expressiveVoice = true
        let expressive = context.stableBlocks(spoken: true).map(\.text).joined()
        #expect(expressive.hasPrefix("Role: Act as Sam, my AI companion"))
        #expect(expressive.contains(PersonaPrompt.voiceCues))
        #expect(!expressive.contains(PersonaPrompt.plainSpeech))
    }

    @Test func savedPersonaIdentifiersRoundTrip() throws {
        for persona in CompanionPersona.allCases {
            let encoded = try JSONEncoder().encode(persona)
            #expect(try JSONDecoder().decode(CompanionPersona.self, from: encoded) == persona)
        }
        for legacy in ["puterJ", "puterK"] {
            #expect(try JSONDecoder().decode(CompanionPersona.self, from: JSONEncoder().encode(legacy)) == .playfulCandid)
        }
    }
}
