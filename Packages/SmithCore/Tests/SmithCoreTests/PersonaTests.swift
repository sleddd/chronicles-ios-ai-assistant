import Foundation
import Testing
@testable import SmithCore

@Suite struct PersonaTests {
    @Test(.enabled(if: SmithContext.personaSent, "Persona is off while the prompt is rebuilt")) func everyProfileOffersConversationalInitiativeInItsOwnVoice() throws {
        var context = SmithContext(snapshot: nil, journalDigest: nil, aboutYou: nil,
                                   recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        var examples = Set<String>()
        for profile in CompanionPersona.allCases {
            let card = profile.card
            // The card's own example for a bored moment, in its dialogue table, is in what is sent
            let row = try #require(card.markdown.components(separatedBy: .newlines).first { $0.hasPrefix("| User is bored | ") })
            let example = row.dropFirst("| User is bored | ".count).dropLast(2)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            #expect(!example.contains("Standby mode"))
            #expect(!example.contains("Specify preference"))
            context.persona = profile
            let sent = context.stableBlocks(spoken: false).map(\.text).joined()
            #expect(sent.contains(example), "\(profile)")
            examples.insert(example)
        }
        #expect(examples.count == CompanionPersona.allCases.count)
    }

    @Test(.enabled(if: SmithContext.personaSent, "Persona is off while the prompt is rebuilt")) func everyProfileReceivesSharedConversationGuidance() {
        var context = SmithContext(snapshot: nil, journalDigest: nil, aboutYou: nil,
                                   recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        for profile in CompanionPersona.allCases {
            context.persona = profile
            let text = context.stableBlocks(spoken: false).map(\.text).joined()
            #expect(text == "You are \(CompanionName.fallback), my AI companion, collaborator, and intellectual partner.\n\n"
                + PersonaPrompt.conversation + "\n\n"
                + profile.card.prompt(companionName: CompanionName.fallback))
            #expect(!text.contains(PersonaPrompt.sharedInstructions) && !text.contains(PersonaPrompt.oneCompanion))
            #expect(!profile.card.markdown.lowercased().contains("quiet companionship"))
        }
    }

    @Test(.enabled(if: SmithContext.personaSent, "Persona is off while the prompt is rebuilt")) func everyProfileSendsItsCardPromptForTheNamedCompanion() {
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
            #expect(text.hasSuffix("\n\n" + card.prompt(companionName: "Alex")))
            #expect(text.hasPrefix("You are Alex, my AI companion"))
            #expect(!text.contains("{name}"))
            #expect(!text.contains(profile.label))
        }
        let prompts = CompanionPersona.allCases.map(\.card.prompt)
        #expect(Set(prompts).count == prompts.count)
        #expect(CompanionPersona.playfulCandid.label == "Playful & Candid")
        #expect(CompanionPersona.playfulCandid.card.prompt.contains("Not talkative then."))
        for blank in ["", "  \n\t"] {
            context.name = blank
            #expect(context.stableBlocks(spoken: false).first?.text.hasPrefix("You are Sam, my AI companion") == true)
        }
    }

    @Test(.enabled(if: SmithContext.personaSent, "Persona is off while the prompt is rebuilt")) func nextTurnSendsNewProfileWithPriorHistory() async throws {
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
        #expect(before.hasPrefix("You are Alex, my AI companion"))
        #expect(before.contains(puterExpression))
        let after = try #require(bodies[2]["system"]?.array?.first?["text"]?.string)
        #expect(after.hasPrefix("You are Alex, my AI companion"))
        #expect(after.contains(CompanionPersona.calmEfficient.card.prompt(companionName: "Alex")))
        #expect(!after.contains(puterExpression))
        #expect(bodies[2]["messages"]?.array == second.messages)
        for provider in [AIProvider.openai, .gemini] {
            let body = OpenAIFormat.body(second, model: "fixture", provider: provider)
            #expect(body["messages"]?.array?.first?["content"]?.string == next.blocks.first?.text)
        }
        #expect(ConverseFormat.body(second, model: "fixture")["system"]?.array?.first?["text"]?.string == next.blocks.first?.text)
    }

    @Test(.enabled(if: SmithContext.personaSent, "Persona is off while the prompt is rebuilt")) func playfulCandidSpokenDeliveryFollowsVoiceCapabilities() throws {
        var context = SmithContext(snapshot: nil, journalDigest: nil, aboutYou: nil,
                                   recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        context.persona = .playfulCandid
        let typed = context.stableBlocks(spoken: false).map(\.text).joined()
        #expect(typed.hasPrefix("You are Sam, my AI companion"))
        #expect(typed.contains(CompanionPersona.playfulCandid.card.prompt(companionName: "Sam")))
        #expect(!typed.contains(PersonaPrompt.plainSpeech))
        #expect(!typed.contains(PersonaPrompt.voiceCues))
        let plain = context.stableBlocks(spoken: true).map(\.text).joined()
        #expect(plain.hasPrefix("You are Sam, my AI companion"))
        #expect(plain.contains(PersonaPrompt.plainSpeech))
        #expect(!plain.contains(PersonaPrompt.voiceCues))

        context.expressiveVoice = true
        let expressive = context.stableBlocks(spoken: true).map(\.text).joined()
        #expect(expressive.hasPrefix("You are Sam, my AI companion"))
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
