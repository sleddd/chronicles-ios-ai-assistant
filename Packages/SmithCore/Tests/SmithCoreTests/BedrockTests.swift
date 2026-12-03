import Foundation
import Testing
@testable import SmithCore

/// Amazon Bedrock as Chronicles sets it up: signed requests, Converse in the Messages API's
/// shape on the way out, and AWS's event stream turned back into Messages API events.
@Suite struct BedrockTests {
    /// AWS's own Signature Version 4 example ("get-vanilla").
    @Test func signsLikeAWSsReferenceExample() throws {
        var req = URLRequest(url: try #require(URL(string: "https://example.amazonaws.com/")))
        req.httpMethod = "GET"
        let creds = BedrockCredentials(region: "us-east-1", accessKeyID: "AKIDEXAMPLE",
                                       secretAccessKey: "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY")
        let date = try #require(ISO8601DateFormatter().date(from: "2015-08-30T12:36:00Z"))
        SigV4.sign(&req, body: Data(), credentials: creds, service: "service", date: date)
        #expect(req.value(forHTTPHeaderField: "authorization") ==
                "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/us-east-1/service/aws4_request, SignedHeaders=host;x-amz-date, Signature=5fa00fa31553b73ebf1942676e86291e8372ff2a2260956d9b8aae1d763fbf31")
        #expect(req.value(forHTTPHeaderField: "x-amz-date") == "20150830T123600Z")
    }

    /// One event-stream frame, as Bedrock sends it.
    func frame(_ headers: [String: String], _ payload: String) -> [UInt8] {
        var h: [UInt8] = []
        for (k, v) in headers.sorted(by: { $0.key < $1.key }) {
            h.append(UInt8(k.utf8.count)); h += Array(k.utf8); h.append(7)
            h += [UInt8(v.utf8.count >> 8), UInt8(v.utf8.count & 0xff)]; h += Array(v.utf8)
        }
        let p = Array(payload.utf8)
        let total = 12 + h.count + p.count + 4
        func be(_ n: Int) -> [UInt8] { [UInt8(n >> 24 & 0xff), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)] }
        return be(total) + be(h.count) + [0, 0, 0, 0] + h + p + [0, 0, 0, 0]
    }

    @Test func eventStreamFramesAreDecoded() throws {
        var d = AWSEventStreamDecoder()
        let bytes = frame([":event-type": "contentBlockDelta", ":message-type": "event"], #"{"delta":{"text":"Hi"}}"#)
            + frame([":event-type": "messageStop", ":message-type": "event"], #"{"stopReason":"end_turn"}"#)
        let msgs = try d.push(bytes)
        #expect(msgs.count == 2)
        #expect(msgs[0].headers[":event-type"] == "contentBlockDelta")
        #expect(String(decoding: msgs[0].payload, as: UTF8.self) == #"{"delta":{"text":"Hi"}}"#)
        #expect(msgs[1].headers[":event-type"] == "messageStop")
    }

    @Test func aFrameLengthNoFrameCanHaveStopsTheStream() {
        // A length of zero (or anything under the smallest frame) would never complete
        var short = AWSEventStreamDecoder()
        #expect(throws: AWSEventStreamDecoder.BadFrame.self) { _ = try short.push([UInt8](repeating: 0, count: 12)) }
        var huge = AWSEventStreamDecoder()
        #expect(throws: AWSEventStreamDecoder.BadFrame.self) { _ = try huge.push([0xff, 0xff, 0xff, 0xff] + [UInt8](repeating: 0, count: 8)) }
    }

    @Test func aToolCallCutOffByTheLengthLimitIsNotAToolCall() {
        var t = ConverseStreamTranslator(model: "m")
        _ = t.translate("contentBlockStart", ["contentBlockIndex": 0, "start": ["toolUse": ["toolUseId": "c1", "name": "find_tasks"]]])
        _ = t.translate("messageStop", ["stopReason": "max_tokens"])
        let stop = t.finish().first { $0.event == "message_delta" }
        #expect(stop?.data.contains("\"max_tokens\"") == true)
    }

    func request() -> ClaudeRequest {
        let tool: JSONValue = ["name": "find_tasks", "description": "Find tasks", "input_schema": ["type": "object", "properties": [:]]]
        var r = ClaudeRequest(model: .sonnet, effort: "low", system: [SystemBlock("You are Smith.", cache: true)], messages: [
            ["role": "user", "content": "What's on today?"],
            ["role": "system", "content": "It is Tuesday morning."],
            ["role": "assistant", "content": [
                ["type": "thinking", "thinking": "hmm", "signature": "sig"],
                ["type": "text", "text": "Let me look."],
                ["type": "tool_use", "id": "t1", "name": "find_tasks", "input": ["day": "today"]],
            ]],
            ["role": "user", "content": [["type": "tool_result", "tool_use_id": "t1", "content": "Two tasks."]]],
        ], tools: [tool, webSearchTool])
        r.userID = "anon-1"
        return r
    }

    @Test func requestIsTranslatedForConverse() throws {
        let body = ConverseFormat.body(request(), model: "global.anthropic.claude-opus-5-5")
        #expect(body["system"]?.array?.first?["text"]?.string == "You are Smith.")
        #expect(body["requestMetadata"]?["user_id"]?.string == "anon-1")
        #expect(body["additionalModelRequestFields"]?["output_config"]?["effort"]?.string == "low")
        let msgs = try #require(body["messages"]?.array)
        // The app's note joins the person's turn: turns alternate
        #expect(msgs.map { $0["role"]?.string ?? "" } == ["user", "assistant", "user"])
        #expect(msgs[0]["content"]?.array?.count == 2)
        #expect(msgs[0]["content"]?.array?[1]["text"]?.string?.contains("It is Tuesday morning.") == true)
        let assistant = try #require(msgs[1]["content"]?.array)
        #expect(assistant[0]["reasoningContent"]?["reasoningText"]?["signature"]?.string == "sig")
        #expect(assistant[1]["text"]?.string == "Let me look.")
        #expect(assistant[2]["toolUse"]?["toolUseId"]?.string == "t1")
        #expect(assistant[2]["toolUse"]?["input"]?["day"]?.string == "today")
        #expect(msgs[2]["content"]?.array?.first?["toolResult"]?["content"]?.array?.first?["text"]?.string == "Two tasks.")
        // Only Smith's own tools: Claude's web search has no equivalent
        let tools = try #require(body["toolConfig"]?["tools"]?.array)
        #expect(tools.count == 1)
        #expect(tools[0]["toolSpec"]?["name"]?.string == "find_tasks")
    }

    @Test func otherModelsGetNoReasoningOrEffortAndToolsBecomeTextWithoutTools() throws {
        var r = request()
        r.tools = []
        let body = ConverseFormat.body(r, model: "amazon.nova-pro-v1:0")
        #expect(body["additionalModelRequestFields"] == nil)
        #expect(body["toolConfig"] == nil)
        #expect(body["inferenceConfig"]?["maxTokens"]?.int == 4096)
        let text = (body["messages"]?.array ?? []).flatMap { $0["content"]?.array ?? [] }
        #expect(text.allSatisfy { $0["toolUse"] == nil && $0["toolResult"] == nil && $0["reasoningContent"] == nil })
        #expect(text.contains { $0["text"]?.string == "Two tasks." })
    }

    func run(_ events: [(String, JSONValue)]) throws -> StreamAccumulator {
        var t = ConverseStreamTranslator(model: "m")
        var acc = StreamAccumulator()
        for (type, p) in events { for e in t.translate(type, p) { _ = try acc.consume(e) } }
        for e in t.finish() { _ = try acc.consume(e) }
        return acc
    }

    @Test func streamedTextAndToolCallsBecomeMessagesEvents() throws {
        let text = try run([
            ("messageStart", ["role": "assistant"]),
            ("contentBlockDelta", ["contentBlockIndex": 0, "delta": ["text": "Hello "]]),
            ("contentBlockDelta", ["contentBlockIndex": 0, "delta": ["text": "there."]]),
            ("contentBlockStop", ["contentBlockIndex": 0]),
            ("messageStop", ["stopReason": "end_turn"]),
        ])
        #expect(text.text == "Hello there.")
        #expect(text.stopReason == "end_turn")

        let tool = try run([
            ("contentBlockDelta", ["contentBlockIndex": 0, "delta": ["reasoningContent": ["text": "thinking"]]]),
            ("contentBlockDelta", ["contentBlockIndex": 0, "delta": ["reasoningContent": ["signature": "s1"]]]),
            ("contentBlockStop", ["contentBlockIndex": 0]),
            ("contentBlockStart", ["contentBlockIndex": 1, "start": ["toolUse": ["toolUseId": "c1", "name": "find_tasks"]]]),
            ("contentBlockDelta", ["contentBlockIndex": 1, "delta": ["toolUse": ["input": "{\"da"]]]),
            ("contentBlockDelta", ["contentBlockIndex": 1, "delta": ["toolUse": ["input": "y\":\"today\"}"]]]),
            ("contentBlockStop", ["contentBlockIndex": 1]),
            ("messageStop", ["stopReason": "tool_use"]),
        ])
        #expect(tool.stopReason == "tool_use")
        #expect(tool.content.first?["type"]?.string == "thinking")
        #expect(tool.content.first?["signature"]?.string == "s1")
        let call = try #require(tool.content.last)
        #expect(call["id"]?.string == "c1")
        #expect(call["input"]?["day"]?.string == "today")
    }

    @Test func guardrailsAndLengthAreReported() throws {
        #expect(try run([("messageStop", ["stopReason": "guardrail_intervened"])]).stopReason == "refusal")
        #expect(try run([("messageStop", ["stopReason": "content_filtered"])]).stopReason == "refusal")
        #expect(try run([("contentBlockDelta", ["contentBlockIndex": 0, "delta": ["text": "abc"]]),
                         ("messageStop", ["stopReason": "max_tokens"])]).stopReason == "max_tokens")
    }

    /// Smith follows whatever Chronicles has selected, when it's on and complete.
    @Test func chroniclesChoiceIsRead() {
        let bedrock = ChroniclesAI.from(["enabled": true, "provider": "bedrock", "model": "global.anthropic.claude-opus-5-5",
                                         "bedrockRegion": "us-east-1", "bedrockAuth": "iam",
                                         "awsAccessKeyId": "AKIA1", "awsSecretAccessKey": "secret", "awsSessionToken": "", "_rev": 3])
        #expect(bedrock?.aiProvider == .bedrock)
        #expect(bedrock?.model == "global.anthropic.claude-opus-5-5")
        #expect(bedrock?.bedrock?.region == "us-east-1")
        #expect(ChroniclesAI.from(["enabled": true, "provider": "bedrock", "model": "m", "bedrockRegion": "us-east-1",
                                   "bedrockApiKey": "Bearer ABSKxyz"])?.bedrock?.apiKey == "ABSKxyz")
        // Off, no keys, no model, or a region that isn't one: not used
        #expect(ChroniclesAI.from(["enabled": false, "provider": "bedrock", "model": "m", "bedrockRegion": "us-east-1", "awsAccessKeyId": "a", "awsSecretAccessKey": "b"]) == nil)
        #expect(ChroniclesAI.from(["enabled": true, "provider": "bedrock", "model": "m", "bedrockRegion": "us-east-1"]) == nil)
        #expect(ChroniclesAI.from(["enabled": true, "provider": "bedrock", "model": "", "bedrockRegion": "us-east-1", "awsAccessKeyId": "a", "awsSecretAccessKey": "b"]) == nil)
        #expect(ChroniclesAI.from(["enabled": true, "provider": "bedrock", "model": "m", "bedrockRegion": "evil.com/x", "awsAccessKeyId": "a", "awsSecretAccessKey": "b"]) == nil)
        #expect(ChroniclesAI.from(["enabled": true, "provider": "openai", "model": "gpt-x", "apiKey": "k"])?.aiProvider == .openai)
        #expect(ChroniclesAI.from(["enabled": true, "provider": "anthropic", "apiKey": "k"])?.apiKey == "k")
    }
}
