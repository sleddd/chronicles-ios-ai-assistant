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
    /// No persona at all: the model as it is, told only that the tools are there.
    public var bare: Bool = false

    public init(name: String = "Smith", snapshot: ChroniclesSnapshot?, journalDigest: String?, aboutYou: String?,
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

    /// System blocks, most stable first so the cache prefix holds: persona,
    /// then what Smith knows about them, then today's facts.
    public func systemBlocks(spoken: Bool) -> [SystemBlock] {
        stableBlocks(spoken: spoken) + [SystemBlock(dayText(), cache: true)]
    }

    /// The part that stays the same for a whole conversation: persona, and what Smith
    /// knows about them. A live chat sends exactly these every turn (the clock and the
    /// day's facts go in the messages instead), so the prefix stays cached and the
    /// model's earlier reasoning, which is tied to the system prompt, stays valid.
    public func stableBlocks(spoken: Bool) -> [SystemBlock] {
        // For now (4 December 2026) the same in every mode: no identity, no character, no
        // rules of conversation, so the model's own way of talking can be seen. Only facts
        // (its name, how replies reach them) and the owner's paragraphs, freedFromAssistant.
        // The safety rule (ChatSafety.baseline) is left out for now too, at the owner's request.
        let called = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = "Your name is \(called.isEmpty ? "Smith" : called).\n\n" + PersonaPrompt.freedFromAssistant
        if spoken { text += "\n\n" + (expressiveVoice ? PersonaPrompt.voiceCues : PersonaPrompt.plainSpeech) }
        return [SystemBlock(text, cache: true)]
    }

    /// `full`: the whole picture of their day (a briefing, a greeting that offers a review,
    /// a question asked through Siri). An ordinary chat turn gets only the clock, their name
    /// and their allergies: their tasks, bills and plans are not in front of Smith at all,
    /// so they cannot become the subject unless the person asks (the tools have them then).
    public func dayText(full: Bool = true) -> String {
        let f = DateFormatter()
        f.timeZone = timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE d MMMM yyyy, h:mm a"
        var parts = ["Now: \(f.string(from: now)) (\(timeZone.identifier))."]
        // Ordinary talk: the clock and nothing else about them. Everything they keep in
        // Chronicles, and everything remembered, is reached through the tools when they ask.
        guard full else { return parts.joined(separator: "\n\n") }
        if let n = snapshot?.displayName { parts.append("Their name: \(n).") }
        if let a = snapshot?.allergies, !a.isEmpty {
            parts.append("Allergies: \(a.joined(separator: ", ")). Never suggest, offer or plan food or drink with these in it.")
        }
        if let weatherLine { parts.append("Weather (bring it up only if they ask, or in the morning briefing): \(weatherLine)") }
        if let snapshot, let o = overview {
            let ef = DateFormatter(); ef.timeZone = timeZone; ef.dateFormat = "EEEE d MMMM 'at' HH:mm"; ef.locale = Locale(identifier: "en_GB")
            parts.append("Chronicles data as of \(ef.string(from: snapshot.exportedAt)).")
            // Background, not an agenda: what they said decides whether any of it comes up
            parts.append("Their day, as background: for when it bears on what they say or they ask. Not a list to report, "
                         + "raise or act on unasked (the morning briefing is the exception).\n" + o.contextText(includeGoal: includeGoalMention))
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
