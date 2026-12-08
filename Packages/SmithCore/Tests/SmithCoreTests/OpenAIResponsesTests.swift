import Foundation
import Testing
@testable import SmithCore

/// OpenAI's Responses API, used when a model refuses tools with reasoning on Chat Completions.
@Suite struct OpenAIResponsesTests {
    let tool: JSONValue = ["name": "find_tasks", "description": "Find tasks", "input_schema": ["type": "object", "properties": [:]]]

    @Test func requestCarriesInstructionsItemsAndFunctionTools() throws {
        var r = ClaudeRequest(model: .sonnet, system: [SystemBlock("You are Sam.")], messages: [
            ["role": "user", "content": "What's on today?"],
            ["role": "system", "content": "It is Tuesday morning."],
            ["role": "assistant", "content": [
                ["type": "thinking", "thinking": "hmm", "signature": "x"],
                ["type": "text", "text": "Let me look."],
                ["type": "tool_use", "id": "t1", "name": "find_tasks", "input": ["day": "today"]],
            ]],
            ["role": "user", "content": [["type": "tool_result", "tool_use_id": "t1", "content": "Two tasks."]]],
        ], tools: [tool, webSearchTool])
        r.userID = "anon-1"
        let body = OpenAIResponsesFormat.body(r, model: "gpt-x")
        #expect(body["instructions"]?.string == "You are Sam.")
        #expect(body["store"]?.bool == false && body["stream"]?.bool == true)
        #expect(body["reasoning_effort"] == nil)
        #expect(body["reasoning"]?["effort"]?.string == r.effort)
        #expect(body["safety_identifier"]?.string == "anon-1")
        let tools = try #require(body["tools"]?.array)
        #expect(tools.count == 1)   // Claude's web search has no equivalent
        #expect(tools[0]["type"]?.string == "function" && tools[0]["name"]?.string == "find_tasks")
        // Not strict: strict would make every optional field required
        #expect(tools[0]["strict"]?.bool == false)
        let items = try #require(body["input"]?.array)
        #expect(items[0]["role"]?.string == "user" && items[0]["content"]?.string == "What's on today?")
        #expect(items[1]["role"]?.string == "developer")
        #expect(items[2]["role"]?.string == "assistant" && items[2]["content"]?.string == "Let me look.")
        #expect(items[3]["type"]?.string == "function_call" && items[3]["call_id"]?.string == "t1")
        #expect(items[3]["arguments"]?.string?.contains("today") == true)
        #expect(items[4]["type"]?.string == "function_call_output" && items[4]["output"]?.string == "Two tasks.")
        #expect(!(body.jsonText.contains("hmm")))   // no thinking sent
    }

    func run(_ events: [JSONValue]) throws -> StreamAccumulator {
        var t = OpenAIResponsesTranslator()
        var acc = StreamAccumulator()
        for e in events { for s in t.translate(e) { _ = try acc.consume(s) } }
        for s in t.finish() { _ = try acc.consume(s) }
        return acc
    }

    @Test func streamedTextAndToolCallsBecomeBlocks() throws {
        let text = try run([
            ["type": "response.created", "response": ["model": "gpt-x"]],
            ["type": "response.output_text.delta", "output_index": 0, "delta": "Hello "],
            ["type": "response.output_text.delta", "output_index": 0, "delta": "there."],
            ["type": "response.completed", "response": ["status": "completed"]],
        ])
        #expect(text.text == "Hello there." && text.stopReason == "end_turn" && text.model == "gpt-x")

        let call = try run([
            ["type": "response.created", "response": ["model": "gpt-x"]],
            ["type": "response.output_item.added", "output_index": 1, "item": ["type": "function_call", "call_id": "c1", "name": "find_tasks"]],
            ["type": "response.function_call_arguments.delta", "output_index": 1, "delta": "{\"da"],
            ["type": "response.function_call_arguments.delta", "output_index": 1, "delta": "y\":\"today\"}"],
            ["type": "response.completed", "response": ["status": "completed"]],
        ])
        #expect(call.stopReason == "tool_use")
        let block = try #require(call.content.first)
        #expect(block["id"]?.string == "c1" && block["name"]?.string == "find_tasks")
        #expect(block["input"]?["day"]?.string == "today")
    }

    @Test func cutOffAndRefusalAreReported() throws {
        let cut = try run([
            ["type": "response.output_item.added", "output_index": 0, "item": ["type": "function_call", "call_id": "c1", "name": "find_tasks"]],
            ["type": "response.function_call_arguments.delta", "output_index": 0, "delta": "{\"da"],
            ["type": "response.incomplete", "response": ["incomplete_details": ["reason": "max_output_tokens"]]],
        ])
        #expect(cut.stopReason == "max_tokens")   // a half-sent call is never run
        let refused = try run([["type": "response.refusal.delta", "delta": "No."], ["type": "response.completed"]])
        #expect(refused.stopReason == "refusal")
    }
}

/// Changing something already in their Media journal: their request naming it, or a plain yes
/// to Smith's offer, is enough; talk about it is not.
@Suite struct MediaWriteRequestTests {
    @Test func updatesNeedARequestNamingItOrAPlainYes() {
        #expect(ChroniclesWriteRequest.allowsMediaUpdate(title: "Touch Not the Cat", in: "Set Touch Not the Cat to 20% read"))
        #expect(ChroniclesWriteRequest.allowsMediaUpdate(title: "Touch Not the Cat", in: "Yes"))
        #expect(ChroniclesWriteRequest.allowsMediaUpdate(title: "Touch Not the Cat", in: "yes please"))
        #expect(!ChroniclesWriteRequest.allowsMediaUpdate(title: "Touch Not the Cat", in: "I'm enjoying Touch Not the Cat"))
        #expect(!ChroniclesWriteRequest.allowsMediaUpdate(title: "Touch Not the Cat", in: "No, don't change it"))
        #expect(!ChroniclesWriteRequest.allowsMediaUpdate(title: "Touch Not the Cat", in: "Set my alarm for six"))
    }

    @Test func addingAcceptsAPlainYesToTheOffer() {
        #expect(ChroniclesWriteRequest.allowsMedia(title: "Dune", in: "Yes, go ahead"))
        #expect(!ChroniclesWriteRequest.allowsMedia(title: "Dune", in: "I watched Dune last night"))
    }
}
