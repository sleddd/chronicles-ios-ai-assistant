import Foundation
import Testing
@testable import SmithCore

/// Nothing personal leaves the device: names, places, organizations, contact details and numbers
/// go out as placeholders and come back as themselves.
@Suite struct PrivacyShieldTests {
    func shield() -> PrivacyShield {
        let shield = PrivacyShield()
        shield.update(people: ["Alexandra Reyes", "Dana"], places: ["Springfield"], organizations: ["Northside Clinic"],
                      keep: ["Sam", "Sertraline", "Headache", "Journal", "Wellness"])
        return shield
    }

    @Test func personalDetailsBecomePlaceholdersThatStay() {
        let privacy = shield()
        let text = """
        Alexandra Reyes asked Dana to call 555-201-3344 or email dana.r@example.com about the visit to Northside Clinic \
        at 42 Oak Hill Road, Apt 3B, Springfield. DOB: 03/14/1985. MRN: 00A12345. Card 4111 1111 1111 1111. \
        Sam reminded her to take Sertraline for the headache and write in her Journal.
        """
        let sent = privacy.scrub(text)
        for personal in ["Alexandra", "Reyes", "Dana", "555-201", "dana.r@", "Northside", "Oak Hill", "Springfield", "03/14", "00A12345", "4111"] {
            #expect(!sent.contains(personal), "\(personal) was sent")
        }
        for kept in ["Sam", "Sertraline", "headache", "Journal", "1985"] {
            #expect(sent.contains(kept), "\(kept) was taken out")
        }
        #expect(sent.contains("[Person ") && sent.contains("[Place ") && sent.contains("[Organization ") && sent.contains("[Birth date 1, 1985]"))
        // The same text goes out the same way, and the same person is always the same placeholder
        #expect(privacy.scrub(text) == sent)
        let again = privacy.scrub("Dana called back.")
        let danaMarker = String(again.prefix { $0 != "]" }) + "]"
        #expect(sent.contains(danaMarker))
        // …and comes back as themselves
        #expect(privacy.restore(sent) == text)
    }

    @Test func requestsGoOutShieldedAndRepliesComeBackWhole() async throws {
        let privacy = shield()
        // The model answers with a placeholder split across two pieces, then calls a tool with one
        _ = privacy.scrub("Dana")
        let dana = privacy.scrub("Dana")
        let split = dana.index(dana.startIndex, offsetBy: 4)
        let reply: [SSEEvent] = [
            SSE.event(["type": "message_start", "message": ["model": "claude-sonnet-5-5"]]),
            SSE.event(["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]]),
            SSE.event(["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": .string("Say hi to " + String(dana[..<split]))]]),
            SSE.event(["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": .string(String(dana[split...]) + " for me.")]]),
            SSE.event(["type": "content_block_stop", "index": 0]),
            SSE.event(["type": "content_block_start", "index": 1, "content_block": ["type": "tool_use", "id": "call1", "name": "save_note", "input": [:]]]),
            SSE.event(["type": "content_block_delta", "index": 1, "delta": ["type": "input_json_delta", "partial_json": .string(#"{"text":"Lunch with "# + dana + #""}"#)]]),
            SSE.event(["type": "content_block_stop", "index": 1]),
            SSE.event(["type": "message_delta", "delta": ["stop_reason": "tool_use"]]),
            SSE.event(["type": "message_stop"]),
        ]
        let provider = RecordingTransport(replies: [reply, SSE.textReply("Done.")])
        let transport = ShieldedTransport(provider, shield: privacy)
        let request = ClaudeRequest(model: .sonnet, system: [SystemBlock("You talk with Alexandra Reyes in Springfield.")],
                                    messages: [["role": "user", "content": "Dana is visiting from Northside Clinic."]])
        var accumulator = StreamAccumulator()
        var shown = ""
        for try await event in transport.stream(request) {
            if case .text(let text) = try accumulator.consume(event) { shown += text }
        }
        // Nothing personal reached the provider, and the model is told how placeholders work
        let sent = try #require(provider.bodies.first)
        for personal in ["Alexandra", "Reyes", "Springfield", "Dana", "Northside"] { #expect(!sent.contains(personal), "\(personal) was sent") }
        #expect(sent.contains("placeholders such as [Person 2]"))
        // They see the name; the tool gets it too
        #expect(shown == "Say hi to Dana for me.")
        let tool = try #require(accumulator.content.first { $0["type"]?.string == "tool_use" })
        #expect(tool["input"]?["text"]?.string == "Lunch with Dana")

        // Next turn: what the model wrote goes back exactly as it wrote it
        let history: [JSONValue] = [
            ["role": "user", "content": "Dana is visiting from Northside Clinic."],
            ["role": "assistant", "content": .array(accumulator.content)],
            ["role": "user", "content": .array([["type": "tool_result", "tool_use_id": "call1", "content": "Saved: Lunch with Dana"]])],
        ]
        _ = try await ChatRunner(transport: transport, tools: []).complete(ClaudeRequest(model: .sonnet, system: [], messages: history))
        let second = try #require(provider.bodies.last)
        #expect(second.contains("Say hi to " + dana + " for me."))
        #expect(second.contains(#"Lunch with "# + dana))
        #expect(!second.contains("Dana"))
    }

    @Test func placeholdersAreNotPlaceholderedAgain() {
        let privacy = shield()
        let once = privacy.scrub("Dana met Alexandra Reyes.")
        #expect(privacy.scrub(once) == once)
    }
}
