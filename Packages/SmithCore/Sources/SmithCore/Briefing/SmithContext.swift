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
    /// Memory is on: the foundational memory section follows the identity line.
    public var memoryEnabled: Bool = false
    /// Sam's hand-set personality dials: the engine's input when no companion has been formed.
    public var handSetPersonality: CompanionPersonality = .default
    /// The companion formed from the questionnaire, if one is kept: its personality drives the
    /// engine, and who it is (interests, tastes, values, pursuits) goes into the instructions.
    public var companionIdentity: CompanionIdentity?
    /// Sam's personality, the conversation engine's input: the formed companion's, or the hand-set dials.
    public var personality: CompanionPersonality { companionIdentity?.personality ?? handSetPersonality }
    /// The selected linguistic voice (an id in the linguistic personality library), or nil for none.
    public var linguisticProfileID: String?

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

    /// The identity line, then who the formed companion is (when there is one), the linguistic voice,
    /// memory's purpose (when memory is on), and, for replies read aloud, what the voice can do. ConversationPromptSnapshot reuses these instructions until their
    /// inputs change. The clock and current facts travel in the message history.
    public func stableBlocks(spoken: Bool) -> [SystemBlock] {
        let whoIsWho = SystemBlock(CompanionSystemPrompt.text(engine: engine, personality: personality, personName: Self.userName(snapshot)))
        var sections: [String] = []
        // Who the formed companion is: its interests, tastes, values and pursuits
        if let companionIdentity {
            sections.append(IdentityContext.stableText(identity: companionIdentity, companionName: CompanionName.resolved(name),
                                                       personName: Self.userName(snapshot)))
        }
        // How replies are put into words: the selected voice only, with its examples
        if let library = LinguisticLibrary.bundled, let profile = library.profile(id: linguisticProfileID) {
            sections.append(LinguisticPrompt.text(library: library, profile: profile, spoken: spoken))
        }
        if memoryEnabled { sections.append(Self.memoryFoundation) }
        if spoken { sections.append(expressiveVoice ? VoiceLines.cues : VoiceLines.plainSpeech) }
        // Who is who in a block of its own, so the current moment can go straight after it
        return sections.isEmpty ? [whoIsWho] : [whoIsWho, SystemBlock(sections.joined(separator: "\n\n"))]
    }

    /// The system prompt for one request: who is who, then the current moment (the time, the
    /// reaction, the expression, memory; rebuilt with every message, so it is always the one
    /// there is), then the rest of the instructions (who the companion is, the voice, memory's
    /// purpose, voice lines).
    public static func withMoment(_ stableBlocks: [SystemBlock], moment: String) -> [SystemBlock] {
        guard let whoIsWho = stableBlocks.first else { return [SystemBlock(moment)] }
        return [whoIsWho, SystemBlock(moment)] + stableBlocks.dropFirst()
    }

    /// The conversation engine, for the companion's chosen name (or the default).
    public var engine: CompanionEngine { CompanionEngine(companionName: CompanionName.resolved(name)) }

    /// What goes with the person's message this turn: the time and the gap since their last
    /// message, how the companion feels right now and why.
    public func momentNote(state: CompanionEngineState, previousMessageAt: Date?) -> String {
        // A selected voice words what the engine expresses; without one, the reaction alone goes
        let hasVoice = LinguisticLibrary.bundled?.profile(id: linguisticProfileID) != nil
        return MomentNote.text(engine: engine, personality: personality, state: state, personName: Self.userName(snapshot),
                               now: now, timeZone: timeZone, previousMessageAt: previousMessageAt, includesExpression: hasVoice)
    }

    /// The name they gave Chronicles, if any.
    public static func userName(_ snapshot: ChroniclesSnapshot?) -> String? {
        let displayName = snapshot?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return displayName.isEmpty ? nil : displayName
    }

    /// What memory contributes, after the identity line (when memory is on). The mechanics are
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
