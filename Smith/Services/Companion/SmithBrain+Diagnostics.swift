import Foundation
import SmithCore

// What one reply's "What was sent" shows besides the request itself: where the time went,
// and how each lookup and each tool at work is named.
extension SmithBrain {
    final class ReplyState {
        var all: [String] = []; var withheld = false; var lookups: [(String, String)] = []
        /// When the request went out, and when the first words appeared (as their audio started, when spoken).
        var began = Date(); var firstShown: Date?
        /// The turn's timeline on the monotonic clock: where the wait until Smith speaks goes.
        var voiceEnded: ContinuousClock.Instant?, transcriptReady: ContinuousClock.Instant?
        var started: ContinuousClock.Instant?, judgmentStarted: ContinuousClock.Instant?, judgmentResolved: ContinuousClock.Instant?
        var selected: ContinuousClock.Instant?, speechRequested: ContinuousClock.Instant?, firstAudio: ContinuousClock.Instant?
        var judgment: String?
    }

    /// Where the wait went, on the monotonic clock: from when they stopped speaking (or sent) to
    /// Smith's first audio. Steps that didn't happen this turn are left out.
    static func timeline(_ replyState: ReplyState, spoken: Bool) -> String {
        guard let start = replyState.voiceEnded ?? replyState.started else { return "" }
        func offsetText(_ instant: ContinuousClock.Instant?) -> String? {
            instant.map { reached in let elapsed = reached - start; return "\(Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)) ms" }
        }
        var lines: [String] = [""]
        // The two waits that matter: the one you feel, and the part the app is responsible for
        if spoken, let audio = replyState.firstAudio {
            if let end = replyState.voiceEnded { lines.append("End of speech → first audio: \(milliseconds(audio - end)) ms (includes the listening pause)") }
            if let ready = replyState.transcriptReady, replyState.voiceEnded != nil { lines.append("Transcript ready → first audio: \(milliseconds(audio - ready)) ms") }
        }
        lines.append("Timeline (from " + (replyState.voiceEnded != nil ? "when you stopped speaking" : "sending") + "):")
        if replyState.voiceEnded != nil, let offset = offsetText(replyState.transcriptReady) { lines.append("Transcript ready: \(offset)") }
        if let offset = offsetText(replyState.started) { lines.append("Reply started: \(offset)") }
        if let offset = offsetText(replyState.judgmentStarted) { lines.append("Judgment started: \(offset)") }
        if let offset = offsetText(replyState.judgmentResolved) { lines.append("Judgment resolved: \(offset)" + (replyState.judgment.map { judgment in " (\(judgment))" } ?? "")) }
        if let offset = offsetText(replyState.selected) { lines.append("Reply chosen: \(offset)") }
        if let offset = offsetText(replyState.speechRequested) { lines.append((spoken ? "Speech requested" : "First sentence ready") + ": \(offset)") }
        if spoken, let offset = offsetText(replyState.firstAudio) { lines.append("First audio: \(offset)") }
        return lines.count > 2 ? lines.joined(separator: "\n") : ""
    }

    private static func milliseconds(_ duration: Duration) -> Int { Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000) }

    static func lookupTitle(_ tool: String) -> String {
        switch tool {
        case "web_search": "Searched the web for"
        case "today_overview": "Looked up: today's overview"
        case "find_tasks": "Looked up: tasks"
        case "goals_progress": "Looked up: goals"
        case "bills_due": "Looked up: bills due (names and dates only)"
        case "journal_summary": "Looked up: journal summary"
        case "morning_briefing": "Looked up: the morning briefing"
        case "search_journal": "Read your journal"
        case "current_time": "Looked up: the time"
        case "weather": "Looked up: the weather"
        case "memory": "Memory"
        case "find_tags": "Looked up: tags on your entries (no entry text)"
        case "find_media": "Looked up: your books, films and shows"
        case "plan_review": "Looked up: your plans for the days ahead"
        case "medications": "Looked up: your medications"
        case "priorities": "Looked up: your priorities list"
        case "react": "Reacted to your message"
        case "discover_tools": "Finding the right tools"
        case "express": "Made a face"
        case "show_day_list": "Put today's list on the screen"
        case "reminders": "Reminders"
        default: "Did in Chronicles: " + tool.replacingOccurrences(of: "_", with: " ")
        }
    }

    static func workingLabel(_ tool: String) -> String {
        switch tool {
        case "web_search": "Looking that up…"
        case "weather": "Checking the weather…"
        case "bills_due": "Checking your bills…"
        case "medications": "Checking your medications…"
        case "react": "Reacting…"
        case "discover_tools": "Thinking"
        case "express": "Thinking"
        case "memory": "Remembering…"
        case "search_journal": "Reading your journal…"
        default: "Checking your plans…"
        }
    }
}
