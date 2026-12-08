import Foundation
import os

/// OpenAI's Responses API, for models that refuse function tools with reasoning on Chat
/// Completions (and may not accept reasoning turned off either). The request is built from the
/// same Chat Completions messages, and the stream is turned into Messages API events.
public enum OpenAIResponsesFormat {
    static let url = URL(string: "https://api.openai.com/v1/responses")!

    public static func body(_ r: ClaudeRequest, model: String) -> JSONValue {
        let system = r.system.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        var items: [JSONValue] = []
        for m in r.messages {
            for chat in OpenAIFormat.messages(from: m, provider: .openai) { items += Self.items(from: chat) }
        }
        var o: [String: JSONValue] = ["model": .string(model), "input": .array(items), "stream": true,
                                      // Nothing kept on OpenAI's side: every request carries the whole conversation
                                      "store": false]
        if !system.isEmpty { o["instructions"] = .string(system) }
        let tools: [JSONValue] = r.tools.compactMap { tool in
            guard let name = tool["name"]?.string, let schema = tool["input_schema"] else { return nil }
            // The Responses API makes tools strict by default, and strict makes every property
            // required: a tool that sets only what was given (sleep alone on the wellness card)
            // would demand every field. Optional stays optional, as on every other provider.
            return ["type": "function", "name": .string(name), "description": tool["description"] ?? "",
                    "parameters": schema, "strict": false]
        }
        // Claude's web search, offered: OpenAI's own in its place (it runs on OpenAI's side)
        let web: [JSONValue] = r.tools.contains { ($0["type"]?.string ?? "").hasPrefix("web_search") } ? [["type": "web_search"]] : []
        if !(tools + web).isEmpty { o["tools"] = .array(tools + web) }
        // How hard to think, as Smith asks Claude (left to the model for anything else)
        if ["low", "medium", "high"].contains(r.effort) { o["reasoning"] = ["effort": .string(r.effort)] }
        if let schema = r.jsonSchema {
            o["text"] = ["format": ["type": "json_schema", "name": "reply", "schema": schema]]
        }
        if let id = r.userID, !id.isEmpty { o["safety_identifier"] = .string(id) }
        return .object(o)
    }

    /// One Chat Completions message as Responses input items.
    static func items(from m: JSONValue) -> [JSONValue] {
        let role = m["role"]?.string ?? "user"
        let text = m["content"]?.string ?? ""
        switch role {
        case "system":
            // A note from the app mid-conversation
            return text.isEmpty ? [] : [["role": "developer", "content": .string(text)]]
        case "assistant":
            var out: [JSONValue] = text.isEmpty ? [] : [["role": "assistant", "content": .string(text)]]
            for call in m["tool_calls"]?.array ?? [] {
                out.append(["type": "function_call", "call_id": call["id"] ?? "",
                            "name": call["function"]?["name"] ?? "", "arguments": call["function"]?["arguments"] ?? "{}"])
            }
            return out
        case "tool":
            return [["type": "function_call_output", "call_id": m["tool_call_id"] ?? "", "output": .string(text)]]
        default:
            return text.isEmpty ? [] : [["role": "user", "content": .string(text)]]
        }
    }
}

/// Turns Responses stream events into the Messages API events Smith reads.
public struct OpenAIResponsesTranslator {
    private var started = false
    private var textIndex: Int?
    private var nextIndex = 0
    /// The response's output index → the tool_use block it became.
    private var toolBlocks: [Int: Int] = [:]
    /// The response's output index → the server_tool_use block a web search became (still open).
    private var searchBlocks: [Int: Int] = [:]
    private var refused = false
    private var stopReason: String?
    public private(set) var finished = false

    public init() {}

    public mutating func translate(_ event: JSONValue) -> [SSEEvent] {
        var out: [SSEEvent] = []
        let type = event["type"]?.string ?? ""
        if type == "error" || type == "response.failed" {
            let message = event["message"]?.string ?? event["response"]?["error"]?["message"]?.string
                ?? event["error"]?["message"]?.string ?? "The AI service stopped with an error."
            out.append(OpenAIStreamTranslator.event(["type": "error", "error": ["message": .string(message)]]))
            return out
        }
        if !started {
            started = true
            out.append(OpenAIStreamTranslator.event(["type": "message_start", "message": ["model": event["response"]?["model"] ?? ""]]))
        }
        switch type {
        case "response.output_text.delta":
            guard let text = event["delta"]?.string, !text.isEmpty else { break }
            if textIndex == nil {
                textIndex = nextIndex; nextIndex += 1
                out.append(OpenAIStreamTranslator.event(["type": "content_block_start", "index": .number(Double(textIndex!)),
                                                         "content_block": ["type": "text", "text": ""]]))
            }
            out.append(OpenAIStreamTranslator.event(["type": "content_block_delta", "index": .number(Double(textIndex!)),
                                                     "delta": ["type": "text_delta", "text": .string(text)]]))
        case "response.refusal.delta":
            refused = true
        case "response.output_item.added" where event["item"]?["type"]?.string == "web_search_call":
            // A web search, shown as Claude's would be: Smith then knows the web was read this reply
            guard let key = event["output_index"]?.int, searchBlocks[key] == nil else { break }
            let i = nextIndex; nextIndex += 1
            searchBlocks[key] = i
            // Text before the search is its own block (as Claude's is): closed here
            if let t = textIndex {
                out.append(OpenAIStreamTranslator.event(["type": "content_block_stop", "index": .number(Double(t))]))
                textIndex = nil
            }
            out.append(OpenAIStreamTranslator.event(["type": "content_block_start", "index": .number(Double(i)),
                                                     "content_block": ["type": "server_tool_use", "id": event["item"]?["id"] ?? .string("ws_\(i)"),
                                                                       "name": "web_search", "input": [:]]]))
        case "response.output_item.done" where event["item"]?["type"]?.string == "web_search_call":
            guard let key = event["output_index"]?.int, let i = searchBlocks.removeValue(forKey: key) else { break }
            if let q = event["item"]?["action"]?["query"]?.string {
                out.append(OpenAIStreamTranslator.event(["type": "content_block_delta", "index": .number(Double(i)),
                                                         "delta": ["type": "input_json_delta", "partial_json": .string(JSONValue.object(["query": .string(q)]).jsonText)]]))
            }
            out.append(OpenAIStreamTranslator.event(["type": "content_block_stop", "index": .number(Double(i))]))
        case "response.output_item.added":
            let item = event["item"] ?? [:]
            guard item["type"]?.string == "function_call", let key = event["output_index"]?.int, toolBlocks[key] == nil else { break }
            let i = nextIndex; nextIndex += 1
            toolBlocks[key] = i
            out.append(OpenAIStreamTranslator.event(["type": "content_block_start", "index": .number(Double(i)),
                                                     "content_block": ["type": "tool_use", "id": item["call_id"] ?? .string("call_\(i)"),
                                                                       "name": item["name"] ?? "", "input": [:]]]))
        case "response.function_call_arguments.delta":
            guard let key = event["output_index"]?.int, let i = toolBlocks[key],
                  let args = event["delta"]?.string, !args.isEmpty else { break }
            out.append(OpenAIStreamTranslator.event(["type": "content_block_delta", "index": .number(Double(i)),
                                                     "delta": ["type": "input_json_delta", "partial_json": .string(args)]]))
        case "response.incomplete":
            // Cut off (length limit, or a content filter): never "tool_use", so a half-sent call isn't run
            let reason = event["response"]?["incomplete_details"]?["reason"]?.string
            stopReason = reason == "content_filter" ? "refusal" : "max_tokens"
        case "response.completed":
            if stopReason == nil { stopReason = "done" }
        default:
            break
        }
        return out
    }

    /// Closes the open blocks and reports why the answer stopped, in the Messages API's words.
    public mutating func finish() -> [SSEEvent] {
        guard !finished else { return [] }
        finished = true
        var out: [SSEEvent] = []
        if !started { out.append(OpenAIStreamTranslator.event(["type": "message_start", "message": ["model": ""]])) }
        let open = ([textIndex].compactMap { $0 } + toolBlocks.values + searchBlocks.values).sorted()
        for i in open { out.append(OpenAIStreamTranslator.event(["type": "content_block_stop", "index": .number(Double(i))])) }
        let stop: String
        if refused || stopReason == "refusal" { stop = "refusal" }
        else if stopReason == "max_tokens" { stop = "max_tokens" }
        else if !toolBlocks.isEmpty { stop = "tool_use" }
        else { stop = "end_turn" }
        out.append(OpenAIStreamTranslator.event(["type": "message_delta", "delta": ["stop_reason": .string(stop)]]))
        out.append(OpenAIStreamTranslator.event(["type": "message_stop"]))
        return out
    }
}

/// Models that have refused tools with reasoning on Chat Completions: they go straight to the
/// Responses API from then on, instead of failing first every time.
enum ResponsesModels {
    private static let known = OSAllocatedUnfairLock(initialState: Set<String>())
    static func needs(_ model: String) -> Bool { known.withLock { $0.contains(model) } }
    static func remember(_ model: String) { known.withLock { _ = $0.insert(model) } }
}
