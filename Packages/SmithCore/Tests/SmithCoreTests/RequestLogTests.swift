import Foundation
import Testing
@testable import SmithCore

/// The request log: what was sent, what came back, and whether a watched word in a
/// reply was in anything Smith sent.
@Suite struct RequestLogTests {
    private func request() -> ClaudeRequest {
        ClaudeRequest(model: .sonnet,
                      system: [SystemBlock("You are Smith."), SystemBlock("Memories: they planted tomatoes.")],
                      messages: [
                          ["role": "user", "content": "Good morning"],
                          ["role": "assistant", "content": [
                              ["type": "thinking", "thinking": "private", "signature": "x"],
                              ["type": "text", "text": "Morning."],
                              ["type": "tool_use", "id": "t1", "name": "today", "input": ["day": "mon"]],
                          ]],
                          ["role": "user", "content": [["type": "tool_result", "tool_use_id": "t1", "content": "Dentist at 3"]]],
                      ])
    }

    private func sse(_ json: String) -> SSEEvent { SSEEvent(event: "x", data: json) }

    @Test func flattensSystemAndMessagesWithoutThinking() {
        let parts = RequestLog.flatten(request())
        #expect(parts.map(\.label) == ["System 1", "System 2", "Message 1 · user", "Message 2 · assistant", "Message 3 · user"])
        #expect(parts[3].text.contains("Morning."))
        #expect(parts[3].text.contains("[tool call today]"))
        #expect(!parts[3].text.contains("private"))
        #expect(parts[4].text == "[tool result] Dentist at 3")
    }

    @Test func tapRecordsModelsReplyAndFallback() {
        var tap = RequestLogTap(request())
        tap.consume(sse(#"{"type":"message_start","message":{"model":"claude-sonnet-5-5"}}"#))
        tap.consume(sse(#"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#))
        tap.consume(sse(#"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Oysters "}}"#))
        tap.consume(sse(#"{"type":"content_block_start","index":1,"content_block":{"type":"fallback","model":"claude-opus-5-5"}}"#))
        tap.consume(sse(#"{"type":"content_block_delta","index":2,"delta":{"type":"text_delta","text":"again."}}"#))
        tap.consume(sse(#"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#))
        let exchange = tap.exchange
        #expect(exchange.reply == "Oysters again.")
        #expect(exchange.fallback)
        #expect(exchange.answeredModels == ["claude-sonnet-5-5", "claude-opus-5-5"])
        #expect(exchange.answeredBy == "claude-opus-5-5")
        #expect(exchange.switchedModel)
        #expect(exchange.stopReason == "end_turn")
    }

    @Test func scanSaysWhetherAWordWasSent() {
        var exchange = LoggedExchange(request: request())
        exchange.reply = "Your tomatoes are thriving. Have you read Borges? Fingerprinting aside, oysters."
        let hits = RequestLogScan.scan(exchange, words: ["tomato", "Borges", "fingerprint", "Oyster", "Dune", " ", "borges"])
        #expect(hits.map(\.word) == ["tomato", "Borges", "fingerprint", "Oyster"])
        #expect(hits[0].sentIn == ["System 2"])
        #expect(!hits[0].notSent)
        #expect(hits[1].notSent)
        #expect(hits[2].inReply == 1)
        #expect(hits[3].notSent)
    }

    @Test func wordsMatchAtTheStartOfAWordOnly() {
        var exchange = LoggedExchange(request: request())
        exchange.reply = "Seashells and a sea story."
        #expect(RequestLogScan.scan(exchange, words: ["sea"]).first?.inReply == 2)
        exchange.reply = "Overseas."
        #expect(RequestLogScan.scan(exchange, words: ["sea"]).isEmpty)
    }

    @Test func recordsOnlyWhileOnAndKeepsTheNewestUpToTheLimit() {
        let log = RequestLog(limit: 2)
        log.record(LoggedExchange(request: request()))
        #expect(log.exchanges.isEmpty)
        log.isEnabled = true
        for _ in 0..<3 { log.record(LoggedExchange(request: request())) }
        #expect(log.exchanges.count == 2)
        log.clear(notify: false)
        #expect(log.exchanges.isEmpty)
    }
}
