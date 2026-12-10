import Foundation
import Testing
@testable import SmithCore

/// OpenAI and Gemini: requests go out in the Chat Completions shape, and their streamed
/// answers come back as the Messages API events the rest of Smith reads.
@Suite struct OtherProvidersTests {
    let tool: JSONValue = ["name": "find_tasks", "description": "Find tasks", "input_schema": ["type": "object", "properties": [:]]]

    func request() -> ClaudeRequest {
        var sampleRequest = ClaudeRequest(model: .sonnet, system: [SystemBlock("You are Smith.")], messages: [
            ["role": "user", "content": "What's on today?"],
            ["role": "system", "content": "It is Tuesday morning."],
            ["role": "assistant", "content": [
                ["type": "thinking", "thinking": "hmm", "signature": "x"],
                ["type": "text", "text": "Let me look."],
                ["type": "tool_use", "id": "t1", "name": "find_tasks", "input": ["day": "today"]],
            ]],
            ["role": "user", "content": [["type": "tool_result", "tool_use_id": "t1", "content": "Two tasks."]]],
        ], tools: [tool, webSearchTool])
        sampleRequest.userID = "anon-1"
        return sampleRequest
    }

    @Test func requestIsTranslatedForOpenAI() throws {
        let body = OpenAIFormat.body(request(), model: "some-model", provider: .openai)
        #expect(body["model"]?.string == "some-model")
        #expect(body["stream"]?.bool == true)
        #expect(body["safety_identifier"]?.string == "anon-1")
        let chatMessages = try #require(body["messages"]?.array)
        #expect(chatMessages.map { $0["role"]?.string ?? "" } == ["system", "user", "system", "assistant", "tool"])
        #expect(chatMessages[0]["content"]?.string == "You are Smith.")
        // Thinking is left out; the tool call is carried with its arguments as JSON text
        #expect(chatMessages[3]["content"]?.string == "Let me look.")
        let call = try #require(chatMessages[3]["tool_calls"]?.array?.first)
        #expect(call["id"]?.string == "t1")
        #expect(call["function"]?["name"]?.string == "find_tasks")
        #expect(call["function"]?["arguments"]?.string == #"{"day":"today"}"#)
        #expect(chatMessages[4]["tool_call_id"]?.string == "t1")
        #expect(chatMessages[4]["content"]?.string == "Two tasks.")
        // Only Smith's own tools: Claude's web search has no equivalent
        let tools = try #require(body["tools"]?.array)
        #expect(tools.count == 1)
        #expect(tools[0]["function"]?["name"]?.string == "find_tasks")
    }

    @Test func openAIDisablesImplicitCachingWhereSupported() {
        for model in ["gpt-5.6", "gpt-5.6-2026-12-01", "gpt-6.2-sol"] {
            let body = OpenAIFormat.body(request(), model: model, provider: .openai)
            #expect(body["prompt_cache_options"]?["mode"]?.string == "explicit")
        }
        let older = OpenAIFormat.body(request(), model: "gpt-5.5", provider: .openai)
        #expect(older["prompt_cache_options"] == nil)
    }

    @Test func geminiGetsNotesAsUserTurnsAndNoSafetyID() throws {
        let body = OpenAIFormat.body(request(), model: "g", provider: .gemini)
        #expect(body["safety_identifier"] == nil)
        #expect(body["prompt_cache_options"] == nil)
        let chatMessages = try #require(body["messages"]?.array)
        #expect(chatMessages.map { $0["role"]?.string ?? "" } == ["system", "user", "assistant", "tool"])
        #expect(chatMessages[1]["content"]?.string?.contains("It is Tuesday morning.") == true)
        #expect(chatMessages[1]["content"]?.string?.hasPrefix("What's on today?") == true)
    }

    func run(_ chunks: [JSONValue]) throws -> StreamAccumulator {
        var translator = OpenAIStreamTranslator()
        var accumulator = StreamAccumulator()
        for chunk in chunks { for event in translator.translate(chunk) { _ = try accumulator.consume(event) } }
        for event in translator.finish() { _ = try accumulator.consume(event) }
        return accumulator
    }

    @Test func streamedTextBecomesTextBlocks() throws {
        let accumulated = try run([
            ["model": "m", "choices": [["delta": ["role": "assistant", "content": "Hello "]]]],
            ["choices": [["delta": ["content": "there."]]]],
            ["choices": [["delta": [:], "finish_reason": "stop"]]],
        ])
        #expect(accumulated.text == "Hello there.")
        #expect(accumulated.stopReason == "end_turn")
        #expect(accumulated.model == "m")
    }

    @Test func streamedToolCallsBecomeToolUse() throws {
        let accumulated = try run([
            ["choices": [["delta": ["tool_calls": [["index": 0, "id": "c1", "type": "function", "function": ["name": "find_tasks", "arguments": "{\"da"]]]]]]],
            ["choices": [["delta": ["tool_calls": [["index": 0, "function": ["arguments": "y\":\"today\"}"]]]]]]],
            // Some providers say "stop" even when they called a tool
            ["choices": [["delta": [:], "finish_reason": "stop"]]],
        ])
        #expect(accumulated.stopReason == "tool_use")
        let block = try #require(accumulated.content.first)
        #expect(block["type"]?.string == "tool_use")
        #expect(block["id"]?.string == "c1")
        #expect(block["name"]?.string == "find_tasks")
        #expect(block["input"]?["day"]?.string == "today")
    }

    @Test func refusalsAndLengthAreReported() throws {
        #expect(try run([["choices": [["delta": ["refusal": "No."]]]]]).stopReason == "refusal")
        #expect(try run([["choices": [["delta": [:], "finish_reason": "content_filter"]]]]).stopReason == "refusal")
        #expect(try run([["choices": [["delta": ["content": "abc"], "finish_reason": "length"]]]]).stopReason == "max_tokens")
    }

    @Test func aToolCallCutOffByTheLengthLimitIsNotAToolCall() throws {
        let accumulated = try run([
            ["choices": [["delta": ["tool_calls": [["index": 0, "id": "c1", "type": "function", "function": ["name": "find_tasks", "arguments": ""]]]]]]],
            ["choices": [["delta": [:], "finish_reason": "length"]]],
        ])
        #expect(accumulated.stopReason == "max_tokens")
    }

    @Test func modelListKeepsOnlyChatModels() {
        let list = AIModelList.chatModels(["models/chat-b", "chat-a", "text-embedding-x", "whisper-1", "models/imagen-3", "tts-1"])
        #expect(list == ["chat-b", "chat-a"])
    }
}
