import Foundation
import Testing
@testable import SmithCore

/// Small jobs in the cloud go to each provider's least expensive model.
@Suite struct LightModelTests {
    @Test func eachProvidersLightModel() {
        var request = ClaudeRequest(model: .sonnet, maxTokens: 100, system: [], messages: [["role": "user", "content": "hi"]])
        request.light = true
        #expect(request.body["model"]?.string == "claude-haiku-5-5")
        request.light = false
        #expect(request.body["model"]?.string == "claude-sonnet-5-5")
        #expect(LightModels.otherProvider(.openai, chosen: "gpt-6") == "gpt-6-luna")
        #expect(LightModels.otherProvider(.openai, chosen: "gpt-6-luna-pro") == "gpt-6-luna")
        #expect(LightModels.otherProvider(.gemini, chosen: "gemini-3-pro") == "gemini-flash-lite-latest")
        #expect(LightModels.bedrock(chosen: "us.anthropic.claude-sonnet-5-5") == "us.anthropic.claude-haiku-4-5-20251001-v1:0")
        #expect(LightModels.bedrock(chosen: "anthropic.claude-sonnet-5-5") == "anthropic.claude-haiku-4-5-20251001-v1:0")
        #expect(LightModels.bedrock(chosen: "global.anthropic.claude-opus-5-5") == "global.anthropic.claude-haiku-4-5-20251001-v1:0")
        // Haiku 4.5 takes no effort setting on Bedrock
        #expect(ConverseFormat.body(request, model: LightModels.bedrock(chosen: "us.anthropic.claude-sonnet-5-5"))["additionalModelRequestFields"] == nil)
    }
}

