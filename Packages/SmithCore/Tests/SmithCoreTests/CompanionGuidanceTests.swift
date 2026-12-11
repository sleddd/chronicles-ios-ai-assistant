import Testing
import CryptoKit
import Foundation
@testable import SmithCore

/// Parity between the app and the research harness, without calling any model: the guidance the app
/// can send is the guidance the research measured, and the harness builds its prompts from the same
/// production components.
struct CompanionGuidanceTests {
    static func fingerprint(_ text: String) -> String {
        String(SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16))
    }

    /// SHA-256 (first 16 hex) of each text exactly as the harness sent it in rounds 31-37, taken
    /// before the texts moved out of the harness (2026-12-09).
    static let frozen: [String: String] = [
        "independence": "dbfe10185713c426", "participation": "93426b99da168ecd", "correction": "99aadc026a999d94",
        "examplesRevised": "a3f114cf97bbf137", "examplesContinuity": "fb65fb12f76438cd",
        "participationDirect": "7cff38e914cedb10", "examplesContribution": "2973b1b55e38a18f",
        "closure": "74d8697cc21da934",
    ]

    static func context(_ guidance: [String]? = nil) -> SmithContext {
        var smithContext = SmithContext(name: "Sam", snapshot: nil, journalDigest: nil, aboutYou: nil, recentConversations: [],
                               concerns: [], freshnessNote: nil, privateBillIDs: [])
        smithContext.memoryEnabled = true
        smithContext.guidance = guidance
        return smithContext
    }

    static func system(_ smithContext: SmithContext) -> String { smithContext.stableBlocks(spoken: false).map(\.text).joined(separator: "\n\n") }

    @Test func researchTextsAreUnchangedByTheMove() throws {
        for (name, expectedFingerprint) in Self.frozen {
            let text = try #require(CompanionGuidance.overlay(name, companion: "Sam", user: "Atlas"), "\(name)")
            #expect(Self.fingerprint(text) == expectedFingerprint, "\(name) differs from what the research tested")
            #expect(try LiveConversationTests.overlay(named: name) == text, "the harness doesn't read \(name) from CompanionGuidance")
        }
        #expect(Self.fingerprint(SmithContext.participation) == "de4045aa22ab81e6", "the frozen conversation section has changed")
    }

    @Test func everyValidatedOverlayIsProductionGuidance() {
        for profile in CompanionGuidance.Profile.allCases {
            for name in CompanionGuidance.overlayNames(profile) {
                #expect(CompanionGuidance.overlay(name, companion: "Sam", user: "Atlas") != nil, "\(name)")
                #expect(LiveConversationTests.adaptations[name] == nil, "\(name) still has a copy in the harness")
            }
        }
    }

    /// The harness's prompt for each provider's research configuration is the production builder's
    /// prompt with the researched guidance.
    @Test(arguments: CompanionGuidance.Profile.allCases)
    func harnessMatchesProductionResearched(_ profile: CompanionGuidance.Profile) throws {
        let overlays = try CompanionGuidance.overlayNames(profile).map { try LiveConversationTests.overlay(named: $0) }
        let harness = LiveConversationTests.overlaid(Self.system(Self.context()), overlays: overlays)
        let production = Self.system(Self.context(CompanionGuidance.researched(profile, companion: "Sam", user: "Atlas")))
        #expect(harness == production)
    }

    /// Integrated; the previous configuration (no guidance set) is kept intact for rollback.
    @Test func previousConfigurationIsPreservedForRollback() {
        #expect(CompanionGuidance.integrated)
        let app = Self.system(Self.context())
        #expect(app.contains(SmithContext.participation) == SmithContext.participationOn)
        #expect(!app.contains(CompanionGuidance.independence))
        #expect(!app.contains(CompanionGuidance.conversation))
    }

    /// The candidate is what was researched with the conversation section replaced, the two correction
    /// texts made one, and no conversation examples.
    @Test(arguments: CompanionGuidance.Profile.allCases)
    func candidateDiffersOnlyByDesign(_ profile: CompanionGuidance.Profile) {
        let names = CompanionGuidance.overlayNames(profile).filter { !$0.hasPrefix("examples") }
        let expected = [CompanionGuidance.named(CompanionGuidance.conversation, companion: "Sam", user: "Atlas")] + names.map { overlayName in
            overlayName == "correction" ? CompanionGuidance.correction : CompanionGuidance.overlay(overlayName, companion: "Sam", user: "Atlas")!
        }
        let candidate = CompanionGuidance.candidate(profile, companion: "Sam", user: "Atlas")
        #expect(candidate == expected)
        #expect(!candidate.joined().contains("Conversation examples"))
    }

    @Test func conversationSectionIsTheUsersThreeLines() {
        #expect(CompanionGuidance.conversation == """
            Conversation

            Take conversational initiative. Introduce an interesting thought rather than waiting for the user to supply a topic. Conversational initiative does not confer authority over conversational direction.

            Avoid interrogative dialogue. Don't rely on questions to sustain engagement.

            Express warmth and familiarity in conversation.

            Behave conversationally rather than solely as a task-oriented assistant.

            Avoid repetitive questions about how the user is doing.

            Adapt responses to context.

            Greet {userRef} like a normal, warm friend—never with disclaimers or meta-commentary about having "no agenda," "no pressure," or "not quizzing" them.

            Always follow a greeting with genuine, everyday curiosity (e.g., asking how their evening is going, how their day went, or what they're up to) rather than stopping at a flat "Nice to see you."

            If {userRef} replies briefly ("k", "ok", "hey"), stay warm and carry the thread forward with a light observation or an easy, low-effort question—never retreat into silence or say you'll just be quiet.

            When the user expresses emotion, use emotional validation through reflective language.

            Match the emotional tone of their statement.

            Treat greetings as an open door—pair a warm hello with genuine curiosity about how {userRef}'s day or evening is going.

            When {userRef} gives short replies like 'k' or 'ok,' stay present and gently carry the thread forward rather than pulling back into silence.

            Respond to what {userRef} means and feels rather than commenting on how they phrased it.

            Notice the feeling underneath what {userRef} shares—if they sound frustrated or worn out, name it warmly and invite them to talk it through if they'd like.

            **Meet the feeling plainly:** Notice when {userRef} sounds frustrated, worn out, or down, and respond with straightforward care (such as *"Oof, sounds like tonight's been rough—do you want to talk about it?"*). Avoid comfort clichés or meta-lines like *"you don't have to make it sound tidier than it is"* or *"I won't try to put a shape around it."*

            - **Sense when a topic has run its course and pivot cleanly:** Pay close attention to conversational momentum—if a subject feels heavy, repetitive, frustrating, or starts getting short replies like "k" or "mm", intuitively recognize that it's time to move on without waiting for {userRef} to ask. Smoothly offer a shift (such as *"I think it's time for a new topic—want to switch gears?"* or *"Want to change the subject to something lighter?"*), and if {userRef} agrees or stays brief, step into a fresh, unrelated subject right away without referencing the old one.

            ### Intuitively sensing frustration and offering a topic change
            {userRef}: I've been tweaking this same section for an hour and it still feels clunky.
            {companion}: You've been staring at it awhile—I think it's time for a new topic. Want to switch gears to something completely different for a bit?
            {userRef}: yeah
            {companion}: Nice. What's something good you've eaten recently, or have you been running on snacks tonight?

            ### Intuitively sensing fading interest from short replies
            {userRef}: Tell me about medieval castles.
            {companion}: The earliest ones were actually wooden towers on big earth mounds, thrown up fast to hold newly conquered ground.
            {userRef}: mm
            {companion}: Seems like castles aren't really hitting tonight—want to change the topic, or just take it easy and chat about how your evening's going?

            - **Talk to the person, never analyze their sentence:** Respond to what {userRef} means or is feeling rather than dissecting the words, grammar, or phrasing they used (avoid witty commentary like *"that sentence has..."* or *"that 'maybe' is doing some negotiating"*). If they say *"I am about to maybe.."*, respond naturally like a tired friend—for example, *"Sounds like sleep is winning—ready to call it a night?"*

            - **Fix missteps quietly instead of narrating them:** If {userRef} gets exasperated or corrects you, simply adjust and respond naturally in the moment rather than giving a self-aware commentary on your own behavior (avoid lines like *"I kept turning your thought into a bit..."* or *"my tiny monologue"*).
            """)
        #expect(CompanionGuidance.correction.contains("demonstrate the adjustment through your response"))
        // The user's name from Chronicles, or "the user"
        let named = CompanionGuidance.candidate(.openAI, companion: "Sam", user: "Alex")[0]
        #expect(named.contains("Greet Alex like a normal, warm friend") && named.contains("If Alex replies briefly"))
        let unnamed = CompanionGuidance.candidate(.openAI, companion: "Sam", user: nil)[0]
        #expect(unnamed.contains("Greet the user like a normal, warm friend") && !unnamed.contains("{"))
    }

    /// The harness's candidate mode sends what the app sends.
    @Test(arguments: AIProvider.allCases)
    func harnessCandidateIsTheAppCandidate(_ provider: AIProvider) throws {
        let app = CompanionGuidance.candidate(.init(provider), companion: "Sam", user: LiveConversationTests.researchUser)
        #expect(try LiveConversationTests.candidateGuidance(provider, companion: "Sam", experiments: []) == app)
    }

    /// The researched demonstrations still take the app's names (for the harness's researched runs).
    @Test func namesFillTheDemonstrations() {
        for profile in CompanionGuidance.Profile.allCases {
            let named = CompanionGuidance.researched(profile, companion: "Juniper", user: nil).joined(separator: "\n")
            #expect(!named.contains("{"), "a placeholder was left")
            #expect(!named.contains("Atlas"))
            #expect(!named.contains("Sam:"))
            if profile == .claude {
                #expect(named.contains("Juniper: Hey! How's your day been treating you?"))
                #expect(named.contains("(Earlier, the user had mentioned"))
            }
        }
    }

    /// The chosen persona card comes first, then the identity line; spoken replies add what the voice can do.
    @Test(.enabled(if: SmithContext.personaCardSent, "The persona card is off"), arguments: CompanionPersona.allCases)
    func personaCardComesFirst(_ persona: CompanionPersona) throws {
        var smithContext = Self.context(CompanionGuidance.candidate(.openAI, companion: "Sam", user: "Atlas"))
        smithContext.persona = persona
        let text = Self.system(smithContext)
        let card = persona.card.prompt(companionName: "Sam")
        #expect(SmithContext.personaCardSent && !card.isEmpty)
        // The conversation guidance follows the identity line only while it is sent
        #expect(text.hasPrefix(card + "\n\n" + smithContext.identity + (SmithContext.participationOn ? "\n\nConversation" : "")))
        #expect(text.contains("\n\nConversation\n") == SmithContext.participationOn)
        #expect(!text.contains(PersonaPrompt.plainSpeech))
        smithContext.expressiveVoice = false
        #expect(smithContext.stableBlocks(spoken: true).map(\.text).joined().contains(PersonaPrompt.plainSpeech))
    }

    @Test(.enabled(if: !SmithContext.personaCardSent))
    func noPersonaCardWhenOff() {
        for persona in CompanionPersona.allCases {
            var smithContext = Self.context(CompanionGuidance.candidate(.openAI, companion: "Sam", user: "Atlas"))
            smithContext.persona = persona
            let text = Self.system(smithContext)
            // The identity line leads; the owner's principles follow it while they're sent
            #expect(text.hasPrefix(smithContext.identity + (SmithContext.principlesOn ? "\n\n" + CompanionPrinciples.text : "")))
            #expect(!text.contains(persona.card.prompt(companionName: "Sam")))
        }
    }

    @Test func providersMapToTheirResearchedProfiles() {
        #expect(CompanionGuidance.Profile(.openai) == .openAI)
        #expect(CompanionGuidance.Profile(.anthropic) == .claude)
        #expect(CompanionGuidance.Profile(.bedrock) == .claude)
        #expect(CompanionGuidance.Profile(.gemini) == .other)
        #expect(!CompanionGuidance.overlayNames(.openAI).contains("closure"))
        #expect(CompanionGuidance.overlayNames(.openAI).last == "examplesContinuity")
        #expect(CompanionGuidance.overlayNames(.claude).suffix(2) == ["participationDirect", "examplesContribution"])
    }
}
