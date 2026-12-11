import Foundation

// What every transport does the same way (Anthropic, Bedrock, OpenAI and Gemini), kept in
// one place so they can't drift apart: the pause check, the anonymized id, the refusal
// report, the request log, the way a failure ends the stream, the polite wait before a retry,
// reading a server-sent event line, and how a translated stream ends.

/// Hands a transport's events on: reports a refusal once, feeds the request log, yields.
/// Lives inside one stream's task and is never shared.
final class StreamEmitter {
    private let continuation: AsyncThrowingStream<SSEEvent, Error>.Continuation
    private let guardrail: AIGuard
    private let countsRefusals: Bool
    private var tap: RequestLogTap?

    init(_ request: ClaudeRequest, guardrail: AIGuard, continuation: AsyncThrowingStream<SSEEvent, Error>.Continuation) {
        self.continuation = continuation
        self.guardrail = guardrail
        countsRefusals = request.countsRefusals
        // The request log (Settings → Request log): only while it is switched on
        tap = RequestLog.shared.isEnabled ? RequestLogTap(request) : nil
    }

    /// The model the provider is really asked for (Chronicles' Bedrock or OpenAI choice, say),
    /// so the log can tell when a different one answered.
    func asking(model: String) { tap?.asked(model: model) }

    func send(_ event: SSEEvent) {
        // A safety refusal (after any fallback) is reported once for the ladder
        if countsRefusals, event.event == "message_delta", event.data.contains("refusal"),
           (try? JSONValue.parse(Data(event.data.utf8)))?["delta"]?["stop_reason"]?.string == "refusal" {
            guardrail.reportRefusal()
        }
        tap?.consume(event)
        continuation.yield(event)
    }

    func send(_ events: [SSEEvent]) { events.forEach(send) }

    func finish() {
        if let tap { RequestLog.shared.record(tap.exchange) }
        continuation.finish()
    }

    func fail(_ error: Error) {
        // A reply the person stopped is not a failed exchange
        if tap != nil, !(error is CancellationError) {
            tap?.failed(error)
            if let tap { RequestLog.shared.record(tap.exchange) }
        }
        continuation.finish(throwing: error)
    }
}

enum GuardedStream {
    /// Runs `work` as a stream: nothing is sent while AI is paused or off, the request
    /// carries the anonymized id, and ending the stream cancels the request.
    static func make(_ request: ClaudeRequest, guardrail: AIGuard,
                     _ work: @escaping @Sendable (ClaudeRequest, StreamEmitter) async throws -> Void) -> AsyncThrowingStream<SSEEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let emitter = StreamEmitter(request, guardrail: guardrail, continuation: continuation)
                do {
                    if let reason = guardrail.unavailable { throw ClaudeError.unavailable(reason) }
                    var request = request
                    if request.userID == nil { request.userID = guardrail.userID }
                    try await work(request, emitter)
                    emitter.finish()
                } catch {
                    emitter.fail(error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

enum HTTPRetry {
    /// What to do with an answer that isn't a 200.
    enum Outcome {
        /// Wait this long and send again (counted: twice at most).
        case retry(after: Double)
        /// Send again at once with whatever `makeRequest` now builds (a different key, another
        /// endpoint). Not counted: the caller allows it once.
        case again
        case fail(Error)
    }

    static let maxRetries = 2
    /// The most of an error answer that is read: enough for any message, never a whole page.
    static let maxErrorBodyBytes = 64 * 1024

    /// Sends until a 200 arrives and hands back its bytes. `failed` sees each other answer
    /// (status, response, body, how many retries so far) and says what to do.
    static func bytes(session: URLSession, makeRequest: () -> URLRequest,
                      failed: (_ status: Int, _ response: HTTPURLResponse?, _ body: Data, _ retries: Int) -> Outcome) async throws -> URLSession.AsyncBytes {
        var retries = 0
        while true {
            let (bytes, response) = try await session.bytes(for: makeRequest())
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            if status == 200 { return bytes }
            var body = Data()
            for try await byte in bytes {
                guard body.count < maxErrorBodyBytes else { break }
                body.append(byte)
            }
            switch failed(status, http, body, retries) {
            case .retry(let after):
                retries += 1
                try await Task.sleep(for: .seconds(after))
            case .again:
                continue
            case .fail(let error):
                throw error
            }
        }
    }

    /// Busy or rate-limited: wait as asked (or a little longer each time) and try again,
    /// twice at most. A wait asked for that is longer than 20 seconds is not waited out.
    /// A 429 with no "retry-after" is a spending limit, not retried, unless
    /// `throttlingWithoutRetryAfter` says this service throttles that way (Bedrock does).
    /// nil = don't retry.
    static func politeWait(status: Int, response: HTTPURLResponse?, retries: Int, alsoBusy: Set<Int> = [],
                           throttlingWithoutRetryAfter: Bool = false) -> Double? {
        let after = response?.value(forHTTPHeaderField: "retry-after").flatMap(Double.init)
        let retryable = (status == 429 && (after != nil || throttlingWithoutRetryAfter)) || alsoBusy.contains(status) || (500...504).contains(status)
        guard retryable, retries < maxRetries, (after ?? 0) <= 20 else { return nil }
        return max(after ?? 0, Double(retries + 1) * 1.5)
    }
}

/// One line of a server-sent event stream: the text after `data:`, or nil for any other line.
enum SSELine {
    static func data(_ line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        return line.dropFirst(5).trimmingCharacters(in: .whitespaces)
    }
}

/// A request turned down because the conversation is longer than the model can read, in each
/// service's words: Anthropic's "prompt is too long", OpenAI's "context_length_exceeded" and
/// "maximum context length", Bedrock's "input is too long", Gemini's "exceeds the maximum number of tokens".
enum ContextLimit {
    static func isTooLong(_ message: String, code: String? = nil) -> Bool {
        if code == "context_length_exceeded" { return true }
        let lowered = message.lowercased()
        return ["prompt is too long", "context_length_exceeded", "maximum context length", "input is too long",
                "exceeds the maximum number of tokens"].contains { phrase in lowered.contains(phrase) }
    }
}

/// How a translated stream (OpenAI, Gemini, Bedrock) ends, in the Messages API's words.
enum TranslatedStop {
    /// A refusal first; then cut off by the length limit (perhaps half-way through a tool call:
    /// never "tool_use", so a call whose input never finished arriving is not run); then tools.
    static func reason(refused: Bool, cutOff: Bool, usedTools: Bool) -> String {
        if refused { return "refusal" }
        if cutOff { return "max_tokens" }
        if usedTools { return "tool_use" }
        return "end_turn"
    }

    /// The events that close a translated stream: a start if none was sent, a stop for each
    /// block still open, the stop reason and the end.
    static func closingEvents(started: Bool, model: String, openBlocks: [Int], stopReason: String) -> [SSEEvent] {
        var events: [SSEEvent] = []
        if !started { events.append(OpenAIStreamTranslator.event(["type": "message_start", "message": ["model": .string(model)]])) }
        for blockIndex in openBlocks.sorted() {
            events.append(OpenAIStreamTranslator.event(["type": "content_block_stop", "index": .number(Double(blockIndex))]))
        }
        events.append(OpenAIStreamTranslator.event(["type": "message_delta", "delta": ["stop_reason": .string(stopReason)]]))
        events.append(OpenAIStreamTranslator.event(["type": "message_stop"]))
        return events
    }
}
