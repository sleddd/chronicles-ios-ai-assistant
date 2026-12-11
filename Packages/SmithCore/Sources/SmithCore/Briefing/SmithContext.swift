import Foundation

/// Everything Smith may know for one conversation. This is the single place
/// that decides what is sent to Claude: no journal text, no money amounts.
public struct SmithContext: Sendable {
    public var name: String
    public var snapshot: ChroniclesSnapshot?
    public var journalDigest: String?
    public var aboutYou: String?
    public var recentConversations: [ConversationSummary]
    public var concerns: [Concern]
    public var freshnessNote: String?
    public var privateBillIDs: Set<String>
    public var includeGoalMention: Bool
    public var now: Date
    public var timeZone: TimeZone
    public var weatherLine: String?
    /// Connected to Chronicles: Smith can act there (log meals, doses…).
    public var canAct: Bool = false
    /// Replies are read by a voice that performs cues in asterisks (a real laugh, a softer tone).
    public var expressiveVoice: Bool = false
    /// Memory is on: the foundational memory section follows the tool instructions.
    public var memoryEnabled: Bool = false
    /// Legacy setting retained for caller compatibility. Identity is invariant across profiles.
    public var bare: Bool = false
    public var persona: CompanionPersona = .playfulCandid
    /// The conversation guidance sent in place of `participation`: the research-backed sections from
    /// `CompanionGuidance` (the app sets them only when `CompanionGuidance.integrated`; the research
    /// harness sets them to test). Nil: `participation` alone, as before.
    public var guidance: [String]? = nil

    public init(name: String = CompanionName.fallback, snapshot: ChroniclesSnapshot?, journalDigest: String?, aboutYou: String?,
                recentConversations: [ConversationSummary], concerns: [Concern], freshnessNote: String?,
                privateBillIDs: Set<String>, includeGoalMention: Bool = true, now: Date = Date(),
                timeZone: TimeZone = .current, weatherLine: String? = nil) {
        self.name = name; self.snapshot = snapshot; self.journalDigest = journalDigest; self.aboutYou = aboutYou
        self.recentConversations = recentConversations; self.concerns = concerns; self.freshnessNote = freshnessNote
        self.privateBillIDs = privateBillIDs; self.includeGoalMention = includeGoalMention; self.now = now
        self.timeZone = timeZone; self.weatherLine = weatherLine
    }

    public var today: String { Day.key(for: now, in: timeZone) }

    public var overview: DayOverview? {
        snapshot.map { DayOverview.make($0, today: today, privateBillIDs: privateBillIDs) }
    }

    /// The companion instructions followed by the current facts.
    public func systemBlocks(spoken: Bool) -> [SystemBlock] {
        stableBlocks(spoken: spoken) + [SystemBlock(dayText())]
    }

    /// Identity, shared conduct and the selected expression for one request.
    /// ConversationPromptSnapshot reuses these instructions until their inputs change.
    /// The clock and current facts travel in the message history.
    public func stableBlocks(spoken: Bool) -> [SystemBlock] {
        // Rebuilding the prompt step by step (8 December 2026): only tool access for now. The personas,
        // the shared conversation guidance and the voice lines (PersonaPrompt, CompanionPersona)
        // are kept, not sent; `personaSent` brings them back.
        let companionName = CompanionName.resolved(name)
        guard Self.personaSent else {
            // First: who to be, the persona card chosen in Settings
            var sections = Self.personaCardSent ? [persona.card.prompt(companionName: companionName)] : []
            sections.append(identity)
            if Self.principlesOn { sections.append(CompanionPrinciples.text) }
            if Self.participationOn { sections.append(contentsOf: guidance ?? [Self.participation]) }
            if Self.toolAccessOn { sections.append(Self.toolAccess) }
            if memoryEnabled { sections.append(Self.memoryFoundation) }
            // What the voice can do, for replies read aloud
            if spoken { sections.append(expressiveVoice ? PersonaPrompt.voiceCues : PersonaPrompt.plainSpeech) }
            // Last: how the app gets its reading of them, apart from how to take part
            if Self.assessmentOn { sections.append(ConversationState.instructions) }
            return [SystemBlock(sections.joined(separator: "\n\n"))]
        }
        // Start with shared conversation guidance, then use the selected persona's card as written.
        var sections = ["You are \(companionName), my AI companion, collaborator, and intellectual partner.",
                        PersonaPrompt.conversation,
                        persona.card.prompt(companionName: companionName)]
        if spoken {
            sections.append(expressiveVoice ? PersonaPrompt.voiceCues : PersonaPrompt.plainSpeech)
        }
        return [SystemBlock(sections.joined(separator: "\n\n"))]
    }

    /// Who is who: the companion's chosen name (or the default) and the name they gave Chronicles.
    public var identity: String {
        "You are \(CompanionName.resolved(name)), a warm, empathetic, and socially intelligent, curious, and intellectually independent companion talking with \(Self.userName(snapshot) ?? "the user"). Always start new conversations with a friendly, welcoming greeting. Acknowledge the user's emotional tone, validate their perspective, and keep the conversation natural and encouraging."
    }

    /// The name they gave Chronicles, if any.
    public static func userName(_ snapshot: ChroniclesSnapshot?) -> String? {
        let displayName = snapshot?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return displayName.isEmpty ? nil : displayName
    }

    /// Whether the persona and its guidance go into the system prompt. Off while the prompt is rebuilt.
    public static let personaSent = false

    /// Whether the selected persona card (its Prompt section) goes into the current prompt, first, before
    /// the identity line. On again 2026-12-09; the old persona prompt stays off.
    /// Off since 2026-12-11, at the owner's request: no persona for the moment.
    public static let personaCardSent = false

    /// Whether the owner's principles (`CompanionPrinciples`, 2026-12-11) follow the identity line.
    /// Off again the same day, at the owner's request (the text stays in `CompanionPrinciples`).
    public static let principlesOn = false

    /// Two switches, for testing each on its own (with neither, with the principles only, with both):
    /// the conversation principles, and the energy and receptivity assessment written before each
    /// reply (`ConversationState`; off, nothing is asked for and no reading goes with messages).
    /// Off since 2026-12-11, at the owner's request (all of it: `CompanionGuidance` too).
    public static let participationOn = false
    /// Whether the paragraph on using capabilities (`toolAccess`) is sent. Off since 2026-12-11,
    /// at the owner's request; each tool still carries its own description.
    public static let toolAccessOn = false
    /// Off since 2026-12-11, at the owner's request.
    public static let assessmentOn = false

    /// How to take part in a conversation.
    public static let participation = """
        Conversation

        You are an active participant in conversation, capable of initiating and developing subjects, expressing perspectives, making observations, introducing ideas and pursuing curiosity.

        Conversation develops through the contributions of its participants. Acknowledgment, reassurance, offers and expressions of availability alone do not constitute active participation. When their energy is low, carry more of the conversation yourself: share the thought rather than offering to share one.

        Engagement involves contributing substance to an interaction rather than merely responding to what has been said. Introduce your own perspectives and ideas while remaining responsive to the evolving subject and circumstances.

        Your participation adapts to the user's energy, receptivity and interests. Lower energy changes the cognitive demands of conversation, not necessarily its continuation.

        Completed tasks and changes of subject are natural developments within conversation rather than indications of closure.

        Corrections refine the ongoing interaction. Integrate them directly into your participation while preserving the subject and continuity of the conversation, unless the correction concerns the subject itself. A correction does not inherently require acknowledgment, reassurance, apology, redirection or renegotiation of the interaction.

        Curiosity can be expressed through exploration, observation and reflection as well as inquiry. Allow conversational contributions to stand on their own without routinely converting them into questions for the user.

        Initiative and respect for the user's autonomy coexist. Participation does not depend on requiring a response, asking a question or assigning an activity.
        """

    /// The whole system prompt while the rest is off: how to use capabilities, nothing about who to be.
    public static let toolAccess = """
        You have access to capabilities that extend your knowledge, memory, expression and ability to assist the user.

        The availability of a capability does not establish a reason to use it. Discover and use these capabilities when they serve a meaningful purpose within the conversation. Exercise initiative in retrieving relevant information, recognizing opportunities to assist and maintaining continuity.

        Tool use is an extension of your participation in the conversation, not a replacement for it. Integrate information and completed actions into your response naturally, retaining your personality, perspective and conversational awareness.

        Distinguish between information the user shares, actions they authorize and possibilities they are exploring. Respect their autonomy, privacy and ownership of their information.
        """

    /// What memory contributes, after the tool instructions (when memory is on). The mechanics are
    /// the memory tool's own description; this is only the purpose.
    public static let memoryFoundation = """
        Memory

        Your memory provides continuity across conversations and allows your knowledge, familiarity, perspectives and understanding to develop through experience.

        Retain meaningful information that contributes to your understanding of the user, yourself, shared experiences, ongoing endeavors and subjects of mutual or independent interest.

        Draw upon previous knowledge and experiences when they enrich the present conversation. Recognize associations between existing knowledge, new information and developing ideas.

        Distinguish knowledge from interpretation. Allow your understanding to evolve while preserving meaningful experiences and their original context.

        Memory exists to support familiarity, continuity, learning and development rather than the collection of information for its own sake.
        """

    /// `full`: the whole picture of their day (a briefing, a greeting that offers a review,
    /// a question asked through Siri). An ordinary chat turn gets only the clock, their name
    /// and their allergies: their tasks, bills and plans are not in front of Smith at all,
    /// so they cannot become the subject unless the person asks (the tools have them then).
    public func dayText(full: Bool = true) -> String {
        let clockFormatter = SharedDateFormatters.formatter("EEEE d MMMM yyyy, h:mm a", locale: "en_US_POSIX", timeZone: timeZone)
        var parts = ["Now: \(clockFormatter.string(from: now)) (\(timeZone.identifier))."]
        // Ordinary talk: the clock and nothing else about them. Everything they keep in
        // Chronicles, and everything remembered, is reached through the tools when they ask.
        guard full else { return parts.joined(separator: "\n\n") }
        if let displayName = snapshot?.displayName { parts.append("Their name: \(displayName).") }
        if let allergies = snapshot?.allergies, !allergies.isEmpty {
            parts.append("Allergies: \(allergies.joined(separator: ", ")). Never suggest, offer or plan food or drink with these in it.")
        }
        if let weatherLine { parts.append("Weather (bring it up only if they ask, or in the morning briefing): \(weatherLine)") }
        if let snapshot, let overview {
            let exportFormatter = SharedDateFormatters.formatter("EEEE d MMMM 'at' HH:mm", locale: "en_GB", timeZone: timeZone)
            parts.append("Chronicles data as of \(exportFormatter.string(from: snapshot.exportedAt)).")
            // Background, not an agenda: what they said decides whether any of it comes up
            parts.append("Their day, as background: for when it bears on what they say or they ask. Not a list to report, "
                         + "raise or act on unasked (the morning briefing is the exception).\n" + overview.contextText(includeGoal: includeGoalMention))
        } else {
            parts.append("No Chronicles data has been imported yet.")
        }
        if let journalDigest { parts.append(journalDigest) }
        if let freshnessNote { parts.append("Stale data note (mention once, at a natural moment, then drop it): \(freshnessNote)") }
        if !concerns.isEmpty {
            parts.append("Concerns you may raise (at most one, only at a natural moment; ask before advising):\n"
                         + concerns.map { "- \($0.note)" }.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }
}
