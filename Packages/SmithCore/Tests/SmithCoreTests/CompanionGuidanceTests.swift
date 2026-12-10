import Testing
import CryptoKit
import Foundation
@testable import SmithCore

/// Parity between the app and the research harness, without calling any model: the guidance the app
/// can send is the guidance the research measured, and the harness builds its prompts from the same
/// production components.
struct CompanionGuidanceTests {
    static func fingerprint(_ s: String) -> String {
        String(SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16))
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
        var ctx = SmithContext(name: "Sam", snapshot: nil, journalDigest: nil, aboutYou: nil, recentConversations: [],
                               concerns: [], freshnessNote: nil, privateBillIDs: [])
        ctx.memoryEnabled = true
        ctx.guidance = guidance
        return ctx
    }

    static func system(_ ctx: SmithContext) -> String { ctx.stableBlocks(spoken: false).map(\.text).joined(separator: "\n\n") }

    @Test func researchTextsAreUnchangedByTheMove() throws {
        for (name, print) in Self.frozen {
            let text = try #require(CompanionGuidance.overlay(name, companion: "Sam", user: "Atlas"), "\(name)")
            #expect(Self.fingerprint(text) == print, "\(name) differs from what the research tested")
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
        #expect(app.contains(SmithContext.participation))
        #expect(!app.contains(CompanionGuidance.independence))
        #expect(!app.contains(CompanionGuidance.conversation))
    }

    /// The candidate differs from what was researched only where it was meant to: the conversation
    /// section and the one consolidated correction section.
    @Test(arguments: CompanionGuidance.Profile.allCases)
    func candidateDiffersOnlyByDesign(_ profile: CompanionGuidance.Profile) {
        let researched = CompanionGuidance.researched(profile, companion: "Sam", user: "Atlas")
        let candidate = CompanionGuidance.candidate(profile, companion: "Sam", user: "Atlas")
        #expect(researched.count == candidate.count)
        #expect(candidate[0] == CompanionGuidance.conversation)
        for (r, c) in zip(researched.dropFirst(), candidate.dropFirst()) where r != c {
            #expect(r == CompanionGuidance.correctionTested && c == CompanionGuidance.correction)
        }
        #expect(candidate.filter { $0.hasPrefix("Correction and accountability") }.count == 1)
    }

    @Test func candidateConversationKeepsTheRestOfTheFrozenSection() {
        let frozen = SmithContext.participation.components(separatedBy: "\n\n")
        let candidate = CompanionGuidance.conversation.components(separatedBy: "\n\n")
        // Frozen: heading, three opening paragraphs, adapts, completed tasks, corrections, curiosity, autonomy
        let kept = [frozen[0], frozen[4], frozen[5], frozen[7], frozen[8]]
        #expect(Array(candidate[0...0]) + Array(candidate[5...]) == kept)
        #expect(!CompanionGuidance.conversation.contains("Corrections refine"))
        #expect(CompanionGuidance.correction.contains("preserving the subject and continuity of the conversation"))
    }

    @Test func namesFillTheDemonstrations() {
        for profile in CompanionGuidance.Profile.allCases {
            let named = CompanionGuidance.candidate(profile, companion: "Juniper", user: nil).joined(separator: "\n")
            #expect(!named.contains("{"), "a placeholder was left")
            #expect(!named.contains("Atlas"))
            #expect(!named.contains("Sam:"))
            if profile == .claude {
                #expect(named.contains("Juniper: Hey! How's your day been treating you?"))
                #expect(named.contains("(Earlier, the user had mentioned"))
            }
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
