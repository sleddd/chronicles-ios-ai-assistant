import Foundation

/// A tool Smith runs on the device (tasks, bills, weather…).
public protocol LocalTool: Sendable {
    var name: String { get }
    var description: String { get }
    var inputSchema: JSONValue { get }
    func run(_ input: JSONValue) async throws -> String
    /// True for a tool that changes something (a write to Chronicles, Smith's memory).
    /// After a web search in the same turn these wait for the person's own go-ahead:
    /// a page Smith read must never be what decides that something gets written.
    var changesData: Bool { get }
    /// True for a tool that brings in text written outside the conversation (the news): it
    /// counts as reading the web, so nothing is changed afterwards without their go-ahead.
    var readsWeb: Bool { get }
}

extension LocalTool {
    public var changesData: Bool { false }
    public var readsWeb: Bool { false }
}

extension LocalTool {
    public var definition: JSONValue {
        [
            "name": .string(name),
            "description": .string(description),
            "input_schema": inputSchema,
            "eager_input_streaming": true,
        ]
    }
}

/// Anthropic's server-side web search.
public let webSearchTool: JSONValue = ["type": "web_search_20260209", "name": "web_search", "max_uses": 5]

public enum ChatEvent: Sendable, Equatable {
    /// A complete sentence, already checked against the banned phrases.
    case sentence(String)
    /// Smith is using a tool ("web_search", "find_tasks"…).
    case working(String)
    /// A tool's answer, which went to Claude (for "what was sent"). For web search, the query.
    case lookedUp(tool: String, result: String)
}

public struct ChatTurnResult: Sendable {
    /// The whole reply as shown (phrase-checked).
    public var text: String
    /// The conversation including this turn, ready for the next request.
    public var messages: [JSONValue]
    /// Something from the web has been read in this conversation and nothing has been
    /// changed on the person's go-ahead since. Hand it to the next turn's `run`.
    public var readTheWeb = false
    /// A tool that changes something (Chronicles, memory, reminders) ran in this turn.
    public var changedData = false
    /// The model's assessment of the conversation (`ConversationState`), as the JSON it wrote
    /// before its reply; nil when it wrote none. Never shown, spoken or kept in `messages`.
    public var conversationState: String?
    /// How long the parts of the reply took, from the request going out.
    public var timing = ReplyTiming()
}

/// Where the time went in one reply (for "What was sent"): what the hidden assessment costs
/// before the first sentence can be shown or spoken.
public struct ReplyTiming: Sendable, Equatable {
    /// The first text from the model (the assessment, when it writes one first).
    public var firstText: Duration?
    /// The assessment finished.
    public var assessmentDone: Duration?
    /// The first sentence of the reply ready to show and speak (before speech is made).
    public var firstSentence: Duration?
    /// The whole reply.
    public var total: Duration?
    /// The assessment's length in characters (about four to a token).
    public var assessmentCharacters = 0
    /// The model's own text as it arrived, before anything was taken out (its first 400 characters),
    /// and how many tool steps came before its first text: when no assessment was found, these show
    /// whether it wrote none or wrote one the app couldn't read.
    public var rawStart = ""
    public var toolStepsBeforeText = 0

    public init() {}

    public var summary: String {
        func ms(_ d: Duration?) -> String {
            guard let d else { return "–" }
            let c = d.components
            return "\(c.seconds * 1000 + c.attoseconds / 1_000_000_000_000_000) ms"
        }
        var lines = ["First text from the model: \(ms(firstText))"]
        if let assessmentDone {
            lines.append("Assessment finished: \(ms(assessmentDone)) (\(assessmentCharacters) characters, about \(assessmentCharacters / 4) tokens)")
            if let firstText { lines.append("Time spent on the assessment: \(ms(assessmentDone - firstText))") }
        } else {
            lines.append("Assessment: none written")
        }
        if toolStepsBeforeText > 0 { lines.append("Tool steps before the first text: \(toolStepsBeforeText)") }
        lines.append("First sentence ready to show or speak: \(ms(firstSentence))")
        lines.append("Whole reply: \(ms(total))")
        return lines.joined(separator: "\n")
    }
}

/// A turn that failed part-way, after its tools had already run. What those tools did
/// is done, so the conversation that led to it is handed back with the error: kept, the
/// next turn knows the reminder was set or the meal logged and doesn't do it again.
public struct ChatTurnFailure: LocalizedError, Sendable {
    /// What went wrong (the transport's or the API's own error).
    public let underlying: any Error
    /// What had been shown before the failure.
    public let text: String
    /// The conversation up to the failure, closed so it can be sent again as it is.
    public let messages: [JSONValue]
    public let changedData: Bool
    public let readTheWeb: Bool

    public var errorDescription: String? { underlying.localizedDescription }
}

/// Runs one user turn: streams the reply, runs local tools, continues paused
/// turns, and hands back sentences as they complete so speech can start early.
public struct ChatRunner: Sendable {
    public let transport: ClaudeTransport
    public let tools: [LocalTool]
    public let phraseGuard: PhraseGuard
    /// Stop a runaway tool loop.
    public var maxRounds = 8
    /// When set, only these of `tools` are offered, and the set can grow between steps
    /// (`more_tools`). nil: every tool is offered.
    public var exposure: ToolExposure?
    /// Awaited before any local tool runs. A speculative reply (`Attunement`) waits here until it is
    /// chosen; a rejected one throws, and its tools never run.
    public var beforeTool: (@Sendable () async throws -> Void)?

    public init(transport: ClaudeTransport, tools: [LocalTool], phraseGuard: PhraseGuard = PhraseGuard()) {
        self.transport = transport; self.tools = tools; self.phraseGuard = phraseGuard
    }

    public func toolDefinitions(webSearch: Bool) -> [JSONValue] {
        if let exposure {
            let names = exposure.current
            return tools.filter { names.contains($0.name) }.sorted { $0.name < $1.name }.map(\.definition)
                + (webSearch && exposure.webSearch ? [webSearchTool] : [])
        }
        // Keep tool order consistent across requests.
        return tools.sorted { $0.name < $1.name }.map(\.definition) + (webSearch ? [webSearchTool] : [])
    }

    /// Said in place of an answer the AI declined to give.
    static let declinedLine = "I can't help with that one."
    /// Said when a turn needed more tool rounds than one turn gets.
    static let stoppedLine = "I had to stop there: that took more steps than I can do in one go. Tell me where to pick it up."
    /// Stands in the history for an answer that was cut off (never shown or spoken).
    static let cutShortNote = "(My answer was cut short.)"
    /// Stands in the history for a message the AI declined: sent again as it was, it would
    /// be declined again on every later turn.
    static let declinedMessageNote = "(Their message here was declined by the AI service, so it is left out.)"

    /// - Parameters:
    ///   - readTheWeb: the last turn's `ChatTurnResult.readTheWeb`: something from the web
    ///     was read earlier in this conversation and nothing has been changed on their
    ///     go-ahead since.
    ///   - personSaidYes: their latest message is a plain go-ahead (`GoAhead.isYes`). Only
    ///     then may a tool change something while `readTheWeb` is carried over.
    public func run(_ base: ClaudeRequest, readTheWeb carriedWeb: Bool = false, personSaidYes: Bool = false,
                    onEvent: @Sendable (ChatEvent) -> Void) async throws -> ChatTurnResult {
        var request = base
        var shown: [String] = []
        var splitter = SentenceSplitter()
        // The hidden assessment the reply begins with comes out before anything else sees the text
        var stateFilter = StateBlockFilter()
        // The reading goes back into the history once, with the round that wrote it
        var readingEchoed = false
        let clock = ContinuousClock()
        let began = clock.now
        var timing = ReplyTiming()
        // A tool has run in this reply (so what follows may repeat what was already said)
        var toolsRan = false

        func emit(_ raw: String) {
            // The reply streams out sentence by sentence, so there is no second draft to ask
            // for: a banned phrase is cut from the sentence before it is shown or spoken
            // Some models write their tool-call markup into the reply as well as making the
            // call: it is never shown or spoken
            let raw = ModelMarkup.strip(raw)
            let clean = phraseGuard.findBanned(in: raw).isEmpty ? raw : phraseGuard.scrub(raw, dropEmpty: true)
            guard !clean.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            // After a tool ran, a model sometimes writes its whole answer again from the top:
            // a sentence already said in this reply isn't shown or spoken a second time
            if toolsRan, shown.contains(where: { Self.sameSentence($0, clean) }) { return }
            shown.append(clean)
            if timing.firstSentence == nil { timing.firstSentence = clock.now - began }
            onEvent(.sentence(clean))
        }

        // Set once anything from the web has been read in this turn
        var readTheWebNow = false
        // From an earlier turn, and still waiting for the person's own go-ahead
        var webStillOpen = carriedWeb
        var changedData = false

        var webOpen: Bool { readTheWebNow || webStillOpen }
        func result() -> ChatTurnResult {
            var t = timing
            t.total = clock.now - began
            t.assessmentCharacters = stateFilter.captured?.count ?? 0
            return ChatTurnResult(text: shown.joined(separator: " "), messages: request.messages, readTheWeb: webOpen, changedData: changedData,
                                  conversationState: stateFilter.captured, timing: t)
        }
        /// A failure after tools ran keeps the conversation so far; any other is thrown as it is.
        func failure(_ error: any Error) -> any Error {
            guard toolsRan, !(error is CancellationError), !Task.isCancelled else { return error }
            var messages = request.messages
            // Closed with an assistant turn, so the next message can follow it
            if messages.last?["role"]?.string != "assistant" { messages.append(["role": "assistant", "content": .string(Self.cutShortNote)]) }
            return ChatTurnFailure(underlying: error, text: shown.joined(separator: " "), messages: messages,
                                   changedData: changedData, readTheWeb: webOpen)
        }

        var round = 0
        for _ in 0..<maxRounds {
            defer { round += 1 }
            // A group asked for in the step before is offered from this one on
            if exposure != nil { request.tools = toolDefinitions(webSearch: true) }
            var acc = StreamAccumulator()
            do {
                for try await e in transport.stream(request) {
                    switch try acc.consume(e) {
                    case .text(let t):
                        if timing.firstText == nil { timing.firstText = clock.now - began; timing.toolStepsBeforeText = round }
                        if timing.rawStart.count < 400 { timing.rawStart += t.prefix(400 - timing.rawStart.count) }
                        let passed = stateFilter.feed(t)
                        if timing.assessmentDone == nil, stateFilter.captured != nil { timing.assessmentDone = clock.now - began }
                        splitter.feed(passed).forEach(emit)
                    case .blockStarted(let type, let name) where type == "tool_use" || type == "server_tool_use":
                        onEvent(.working(name ?? type))
                    default: break
                    }
                }
                // A stream that was stopped ends quietly: what arrived is not an answer
                try Task.checkCancellation()
            } catch {
                throw failure(error)
            }
            let rest = stateFilter.flush()
            if timing.assessmentDone == nil, stateFilter.captured != nil { timing.assessmentDone = clock.now - began }
            splitter.feed(rest).forEach(emit)
            splitter.flush().forEach(emit)
            // The reply goes back with its reading, tagged, so its own past replies show the model the
            // reading it writes each time (Luna drops it otherwise; the display never shows it)
            let reading = readingEchoed ? nil : stateFilter.captured
            if reading != nil { readingEchoed = true }
            request.messages.append(["role": "assistant", "content": .array(Self.echo(Self.withStateBlock(acc.contentForEcho, reading: reading)))])

            // Web searches: what was searched for (the results go to Claude from the search itself)
            if acc.content.contains(where: { ($0["type"]?.string ?? "").hasPrefix("server_tool_use") || ($0["type"]?.string ?? "").hasSuffix("_tool_result") }) {
                readTheWebNow = true
            }
            for block in acc.content where block["type"]?.string == "server_tool_use" {
                if let q = block["input"]?["query"]?.string { onEvent(.lookedUp(tool: block["name"]?.string ?? "web_search", result: q)) }
            }
            switch acc.stopReason {
            case "tool_use":
                var results: [JSONValue] = []
                for block in acc.contentForEcho where block["type"]?.string == "tool_use" {
                    let id = block["id"]?.string ?? ""
                    let name = block["name"]?.string ?? ""
                    guard !acc.invalidToolIDs.contains(id) else {
                        results.append(toolResult(id, "The tool input was incomplete or not valid JSON. Try again.", error: true))
                        continue
                    }
                    guard let tool = tools.first(where: { $0.name == name }), exposure?.contains(name) ?? true else {
                        results.append(toolResult(id, "No tool named \(name).", error: true))
                        continue
                    }
                    if tool.changesData, readTheWebNow {
                        results.append(toolResult(id, "Not done. You searched the web in this reply, and after reading from the web nothing is changed without the person's own go-ahead. Tell them what you would do and ask; do it only once they answer.", error: false))
                        continue
                    }
                    if tool.changesData, webStillOpen, !personSaidYes {
                        results.append(toolResult(id, "Not done. Something from the web was read earlier in this conversation, and after that nothing is changed until the person plainly says yes to it. Tell them what you would do and ask; do it once they say yes.", error: false))
                        continue
                    }
                    // Stopped, or locked, while an earlier tool ran: the rest are not run
                    do { try Task.checkCancellation() } catch { throw failure(error) }
                    // A speculative reply's tools run only once the reply is chosen
                    if let beforeTool { do { try await beforeTool() } catch { throw failure(error) } }
                    do {
                        let out = try await tool.run(block["input"] ?? [:])
                        if tool.readsWeb { readTheWebNow = true }
                        onEvent(.lookedUp(tool: name, result: out))
                        results.append(toolResult(id, out, error: false))
                    } catch {
                        // A Chronicles failure is described in Smith's words, never the server's
                        let why = (error as? ChroniclesError)?.forModel ?? error.localizedDescription
                        results.append(toolResult(id, "Tool failed: \(why)", error: true))
                    }
                    toolsRan = true
                    if tool.changesData {
                        changedData = true
                        // Done on their go-ahead: the web read before it is answered for
                        webStillOpen = false
                    }
                }
                // All results go back together in one user message.
                request.messages.append(["role": "user", "content": .array(results)])
                do { try Task.checkCancellation() } catch { throw failure(error) }
            case "pause_turn":
                continue // a long server-side search paused; resend so it carries on
            case "refusal":
                if shown.isEmpty { emit(Self.declinedLine) }
                let said: JSONValue = ["role": "assistant", "content": .string(shown.joined(separator: " "))]
                // The message that was declined would be declined again on every later turn
                // (and counted each time), so it is not sent again. Nothing after it is kept
                // either, unless a tool had already changed something: that record stays.
                if !changedData, let asked = base.messages.lastIndex(where: { $0["role"]?.string == "user" }) {
                    request.messages = Array(base.messages[..<asked])
                        + [["role": "user", "content": .string(Self.declinedMessageNote)], said]
                } else if let last = request.messages.indices.last {
                    // The partial turn isn't kept (it may hold half a tool call): what was said instead is
                    request.messages[last] = said
                }
                return result()
            case "model_context_window_exceeded":
                throw failure(ClaudeError.api("This conversation has grown too long for me to hold. Tap Done (I'll keep a summary) and start a new one."))
            default: // end_turn, max_tokens, stop_sequence
                // Cut off (the length limit) while asking for a tool: that request was never
                // answered, and the API refuses any later message while it sits in the history
                if let last = request.messages.indices.last, let content = request.messages[last]["content"]?.array,
                   content.contains(where: { $0["type"]?.string == "tool_use" }) {
                    let kept = content.filter { $0["type"]?.string == "text" && !($0["text"]?.string ?? "").isEmpty }
                    request.messages[last] = ["role": "assistant", "content": .array(kept.isEmpty ? [["type": "text", "text": .string(Self.cutShortNote)]] : kept)]
                }
                return result()
            }
        }
        // More rounds than one turn gets: said plainly, and the history closed with it
        // (it ends on the last tool results, which the next message can't follow unanswered)
        emit(Self.stoppedLine)
        let closing: JSONValue = ["role": "assistant", "content": .string(Self.stoppedLine)]
        if request.messages.last?["role"]?.string == "assistant", let last = request.messages.indices.last {
            // A paused search that never finished: its half-done turn isn't kept
            request.messages[last] = closing
        } else {
            request.messages.append(closing)
        }
        return result()
    }

    /// The same sentence, give or take spacing, capitals and the punctuation at its end.
    static func sameSentence(_ a: String, _ b: String) -> Bool {
        func norm(_ s: String) -> String {
            s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces))
        }
        let x = norm(a)
        return !x.isEmpty && x == norm(b)
    }

    /// The assistant turn as it goes back into the history. The API refuses an assistant
    /// turn with nothing in it (and every later message after it), so an answer that
    /// came back empty is kept as a short note instead.
    static func echo(_ content: [JSONValue]) -> [JSONValue] {
        let hasSomething = content.contains { b in
            b["type"]?.string != "text" || !(b["text"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return hasSomething ? content : [["type": "text", "text": "(No answer.)"]]
    }

    /// The assistant turn for the history: any reading taken out of its text, however it was
    /// written, and the reading of this round put back in front, tagged.
    static func withStateBlock(_ content: [JSONValue], reading: String?) -> [JSONValue] {
        let rest = withoutStateBlock(content)
        guard let reading else { return rest }
        let block: JSONValue = ["type": "text", "text": .string(StateBlockFilter.open + reading + StateBlockFilter.close)]
        return [block] + rest
    }

    /// The assistant turn with the hidden assessment taken out of its text. A text block left
    /// empty goes: the API refuses empty ones.
    static func withoutStateBlock(_ content: [JSONValue]) -> [JSONValue] {
        content.compactMap { block in
            guard block["type"]?.string == "text", let text = block["text"]?.string, text.contains(StateBlockFilter.open) || StateBlockFilter.startsWithAssessment(text) else { return block }
            let rest = StateBlockFilter.strip(text)
            guard !rest.isEmpty, case .object(var o) = block else { return nil }
            o["text"] = .string(rest)
            return .object(o)
        }
    }

    private func toolResult(_ id: String, _ content: String, error: Bool) -> JSONValue {
        var o: [String: JSONValue] = ["type": "tool_result", "tool_use_id": .string(id), "content": .string(content)]
        if error { o["is_error"] = true }
        return .object(o)
    }

    /// One short request with no tools, e.g. a summary. Returns the text.
    /// - Parameter whole: throw when the answer was cut off by the length limit, instead of
    ///   handing back the part that arrived (for an answer that is only any use complete:
    ///   a safety verdict, a rule check).
    public func complete(_ request: ClaudeRequest, whole: Bool = false) async throws -> String {
        var acc = StreamAccumulator()
        for try await e in transport.stream(request) { _ = try acc.consume(e) }
        // A stream that was stopped ends quietly: half an answer is not the answer
        try Task.checkCancellation()
        if acc.stopReason == "refusal" { throw ClaudeError.refused }
        if whole, acc.stopReason == "max_tokens" { throw ClaudeError.api("The AI's answer was cut short.") }
        return acc.text
    }
}

/// Whether what they just said is a plain go-ahead ("yes", "go ahead", "please do").
/// Used after Smith has read from the web: nothing is changed until they say so themselves.
public enum GoAhead {
    static let yes = try! NSRegularExpression(
        pattern: #"^\s*(yes|yeah|yep|yup|sure|ok|okay|please do|yes please|go ahead|go for it|do it|do that|do so|confirm|confirmed|that's right|that is right|correct|absolutely|definitely|sounds good|please)\b"#,
        options: [.caseInsensitive])
    static let no = try! NSRegularExpression(
        pattern: #"\b(no|not|don't|do not|never|wait|stop|cancel|hold on|instead|actually)\b"#, options: [.caseInsensitive])

    /// A short message that opens with a yes and takes nothing back.
    public static func isYes(_ message: String) -> Bool {
        let t = message.replacingOccurrences(of: "’", with: "'")
        guard t.split(whereSeparator: \.isWhitespace).count <= 12 else { return false }
        let range = NSRange(t.startIndex..., in: t)
        return yes.firstMatch(in: t, range: range) != nil && no.firstMatch(in: t, range: range) == nil
    }
}

/// A model's own tool-call markup, when it leaks into the words of a reply
/// ("<｜DSML｜function_calls>", "<｜DSML｜invoke name="…">" and their closing tags).
public enum ModelMarkup {
    public static func strip(_ s: String) -> String {
        guard s.contains("DSML") || s.contains("function_calls") else { return s }
        var t = s.replacingOccurrences(
            of: #"<\s*/?\s*[｜|]\s*DSML\s*[｜|]\s*[A-Za-z_]*(?:\s+[A-Za-z_]+\s*=\s*"[^"]*")*\s*>?"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"</?\s*(?:antml:)?function_calls\s*>"#, with: " ", options: .regularExpression)
        return t.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
    }
}

/// Splits streamed text into sentences so each can be checked and spoken as soon as it's complete.
public struct SentenceSplitter: Sendable {
    private var buffer = ""
    public init() {}

    public mutating func feed(_ text: String) -> [String] {
        buffer += text
        var out: [String] = []
        while let end = Self.boundary(in: buffer) {
            let sentence = String(buffer[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = String(buffer[end...])
            if !sentence.isEmpty { out.append(sentence) }
        }
        return out
    }

    public mutating func flush() -> [String] {
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return rest.isEmpty ? [] : [rest]
    }

    /// End of the first complete sentence: . ! ? (plus closing quotes/brackets) followed by whitespace, or a newline.
    static func boundary(in s: String) -> String.Index? {
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == "\n" { return s.index(after: i) }
            if ".!?…".contains(c) {
                var j = s.index(after: i)
                while j < s.endIndex, "\"'”’)]".contains(s[j]) { j = s.index(after: j) }
                if j < s.endIndex, s[j].isWhitespace {
                    // Don't split "e.g. " / "Dr. " / "10.30": need a lowercase-free word before or a real stop.
                    if c == ".", Self.isAbbreviation(before: i, in: s) { i = s.index(after: i); continue }
                    return j
                }
            }
            i = s.index(after: i)
        }
        return nil
    }

    static let abbreviations: Set<String> = ["e.g", "i.e", "dr", "mr", "mrs", "ms", "st", "vs", "etc", "approx", "no"]

    static func isAbbreviation(before dot: String.Index, in s: String) -> Bool {
        var start = dot
        while start > s.startIndex {
            let p = s.index(before: start)
            if s[p].isWhitespace { break }
            start = p
        }
        return abbreviations.contains(String(s[start..<dot]).lowercased())
    }
}
